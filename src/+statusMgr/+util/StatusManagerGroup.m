classdef StatusManagerGroup < handle
    %STATUSMANAGERGROUP Own one stack and a registry of named outputs.
    % Normal removal closes owned outputs and detaches borrowed observers.
    % Clear closes writers before observers. The group's stack is retained.
    properties (SetAccess = private)
        Stack
    end
    properties (Access = private)
        Outputs (1,1) dictionary = configureDictionary("string","cell")
        Finalizing = false
    end
    methods
        function obj = StatusManagerGroup()
            obj.Stack = statusMgr.Stack();
        end
        function addOutput(obj, name, output, options)
            %ADDOUTPUT Register a unique name and bind an output to this group.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
                output (1,1) statusMgr.output.Output
                options.Owned (1,1) logical = false
            end
            name = string(name);
            obj.checkNewName(name);
            if output.isBusy(), error("statusMgr:Output:Busy","The output is busy."); end
            output.registerOwner(obj);
            try
                if isa(output,"statusMgr.internal.view.StatusViewInterface")
                    output.setStack(obj.Stack);
                elseif isa(output,"statusMgr.output.FileWriter")
                    output.setContext(statusMgr.internal.WriteContext(obj.Stack,name,"output:write"));
                end
                obj.Outputs{name} = struct(Output=output,Owned=options.Owned);
            catch cause
                output.releaseOwner(obj);
                rethrow(cause);
            end
        end
        function addFileWriter(obj, name, options)
            %ADDFILEWRITER Create, open and own a named UTF-8 writer.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
                options.Filename {mustBeTextScalar,mustBeNonmissing}
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
                options.Mode (1,1) string {mustBeMember(options.Mode,["w","a"])} = "w"
                options.Identifier (1,1) string = "output:write"
            end
            name = string(name);
            obj.checkNewName(name);
            output = statusMgr.output.FileWriter(options.Filename, ...
                BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval);
            try
                output.open(options.Mode);
                obj.addOutput(name,output,Owned=true);
                output.setContext(statusMgr.internal.WriteContext(obj.Stack,name,options.Identifier));
            catch cause
                delete(output);
                obj.reportFailure(cause);
                rethrow(cause);
            end
        end
        function output = getOutput(obj, name)
            %GETOUTPUT Return the output registered under a name.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
            end
            name = string(name);
            if ~isKey(obj.Outputs,name)
                error("statusMgr:StatusManagerGroup:UnknownOutput","No output named '%s' exists.",name);
            end
            entry = obj.Outputs{name};
            output = entry.Output;
            if ~isvalid(output)
                error("statusMgr:StatusManagerGroup:InvalidOutput","Output '%s' was deleted outside its group.",name);
            end
        end
        function names = outputNames(obj)
            %OUTPUTNAMES Return registered names in insertion order.
            names = reshape(keys(obj.Outputs),1,[]);
        end
        function outputs = findOutputs(obj, options)
            %FINDOUTPUTS Find outputs by class and/or instance.
            arguments
                obj (1,1)
                options.Class (1,1) string = ""
                options.Instance (1,:) statusMgr.output.Output {mustBeScalarOrEmpty} = statusMgr.output.Output.empty(1,0)
            end
            outputs = statusMgr.output.Output.empty(1,0);
            entries = values(obj.Outputs);
            for k = 1:numel(entries)
                output = entries{k}.Output;
                if isvalid(output) && (options.Class == "" || isa(output,options.Class)) ...
                        && (isempty(options.Instance) || output == options.Instance)
                    outputs(end+1) = output; %#ok<AGROW>
                end
            end
        end
        function tf = hasOutput(obj, name)
            %HASOUTPUT Whether a name is registered in this group.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
            end
            tf = isKey(obj.Outputs,string(name));
        end
        function count = writeData(obj, name, text)
            %WRITEDATA Accept one explicit text record.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
                text {mustBeTextScalar,mustBeNonmissing}
            end
            writer = obj.getWriter(name);
            try
                count = writer.writeText(text);
            catch cause
                obj.reportFailure(cause);
                rethrow(cause);
            end
        end
        function flushOutput(obj, name)
            %FLUSHOUTPUT Flush a text writer immediately.
            writer = obj.getWriter(name);
            try
                writer.flush();
            catch cause
                obj.reportFailure(cause);
                rethrow(cause);
            end
        end
        function checkpointOutput(obj, name)
            %CHECKPOINTOUTPUT Check a text writer's flush interval.
            writer = obj.getWriter(name);
            try
                writer.checkpoint();
            catch cause
                obj.reportFailure(cause);
                rethrow(cause);
            end
        end
        function value = outputStatistics(obj, name)
            %OUTPUTSTATISTICS Return a text writer's counters, including during close.
            writer = obj.getOutput(name);
            if ~isa(writer,"statusMgr.output.TextWriter")
                error("statusMgr:Output:NotTextWriter","This output does not accept text records.");
            end
            value = writer.statistics();
        end
        function removeOutput(obj, name)
            %REMOVEOUTPUT Close an owned output or detach a borrowed one.
            obj.finalizeOutput(string(name),"remove");
        end
        function value = closeOutput(obj, name)
            %CLOSEOUTPUT Explicitly close and unregister an output, including borrowed outputs.
            value = obj.finalizeOutput(string(name),"close");
        end
        function abortOutput(obj, name)
            %ABORTOUTPUT Discard pending data and unregister an output.
            obj.finalizeOutput(string(name),"abort");
        end
        function cleanup = addOutputScoped(obj, name, output, options)
            %ADDOUTPUTSCOPED Register an output until the returned cleanup is released.
            arguments
                obj (1,1)
                name {mustBeTextScalar,mustBeNonmissing}
                output (1,1) statusMgr.output.Output
                options.Owned (1,1) logical = false
            end
            name = string(name);
            obj.addOutput(name,output,Owned=options.Owned);
            cleanup = onCleanup(@() statusMgr.util.StatusManagerGroup.scopedRemove(obj,name,output));
        end
        function closeAll(obj)
            %CLOSEALL Finish every owned output, retaining the stack.
            obj.finalizeAll("remove");
        end
        function abortAll(obj)
            %ABORTALL Release owned outputs without committing pending data.
            obj.finalizeAll("discard");
        end
        function delete(obj)
            try
                obj.abortAll();
            catch
                % Destruction is best effort; explicit closeAll reports failures.
            end
        end
    end
    methods (Hidden)
        function assertNewOutputName(obj, name)
            obj.checkNewName(string(name));
        end
        function checkIdle(obj)
            obj.assertActive();
            entries = values(obj.Outputs);
            for k = 1:numel(entries)
                output = entries{k}.Output;
                if isvalid(output) && output.isBusy()
                    error("statusMgr:Output:Busy","The group contains a busy output.");
                end
            end
        end
    end
    methods (Access = private)
        function assertActive(obj)
            if obj.Finalizing
                error("statusMgr:Output:Busy","The group is finalizing its outputs.");
            end
        end
        function checkNewName(obj, name)
            obj.assertActive();
            if strlength(name) == 0
                error("statusMgr:StatusManagerGroup:EmptyOutputName","An output name cannot be empty.");
            end
            if isKey(obj.Outputs,name)
                error("statusMgr:StatusManagerGroup:DuplicateOutput","Output '%s' already exists.",name);
            end
        end
        function writer = getWriter(obj, name)
            obj.assertActive();
            writer = obj.getOutput(name);
            if ~isa(writer,"statusMgr.output.TextWriter")
                error("statusMgr:Output:NotTextWriter","This output does not accept text records.");
            end
            if writer.isBusy(), error("statusMgr:Output:Busy","The output is busy."); end
        end
        function value = finalizeOutput(obj, name, action)
            obj.assertActive();
            output = obj.getOutput(name);
            if output.isBusy(), error("statusMgr:Output:Busy","The output is busy."); end
            obj.Finalizing = true;
            cleanup = onCleanup(@() obj.finishFinalization());
            [value,failure] = obj.finalizeEntry(name,action);
            if ~isempty(failure), rethrow(failure); end
        end
        function finalizeAll(obj, action)
            obj.assertActive();
            names = obj.outputNames();
            isWriter = false(size(names));
            for k = 1:numel(names)
                entry = obj.Outputs{names(k)};
                output = entry.Output;
                if isvalid(output) && output.isBusy()
                    error("statusMgr:Output:Busy","Output '%s' is busy.",names(k));
                end
                isWriter(k) = isa(output,"statusMgr.output.TextWriter");
            end
            names = [names(isWriter),names(~isWriter)];
            obj.Finalizing = true;
            cleanup = onCleanup(@() obj.finishFinalization());
            failure = [];
            for k = 1:numel(names)
                [~,cause] = obj.finalizeEntry(names(k),action);
                failure = statusMgr.util.StatusManagerGroup.combine(failure,cause);
            end
            if ~isempty(failure), rethrow(failure); end
        end
        function [value,failure] = finalizeEntry(obj, name, action)
            entry = obj.Outputs{name};
            output = entry.Output;
            failure = [];
            value = [];
            if isvalid(output)
                try
                    if action == "close" || (action == "remove" && entry.Owned)
                        output.close();
                    elseif action == "abort" || (action == "discard" && entry.Owned)
                        output.abort();
                    elseif isa(output,"statusMgr.internal.view.StatusViewInterface") ...
                            && isequal(output.Stack,obj.Stack)
                        output.close();
                    end
                    if isa(output,"statusMgr.output.TextWriter"), value = output.statistics(); end
                catch cause
                    failure = cause;
                    obj.reportFailure(cause);
                    try
                        if entry.Owned, output.abort(); end
                    catch cleanupFailure
                        failure = addCause(failure,cleanupFailure);
                    end
                end
                try
                    if isa(output,"statusMgr.output.FileWriter"), output.setContext([]); end
                    output.releaseOwner(obj);
                    if entry.Owned, delete(output); end
                catch cause
                    failure = statusMgr.util.StatusManagerGroup.combine(failure,cause);
                end
            end
            obj.Outputs = remove(obj.Outputs,name);
        end
        function finishFinalization(obj)
            if isvalid(obj), obj.Finalizing = false; end
        end
        function reportFailure(obj, cause)
            if ~isvalid(obj.Stack), return; end
            try
                current = obj.Stack.CurrentStatus;
                if current.Type ~= statusMgr.StatusType.Error || ~isequal(current.Data,cause)
                    obj.Stack.addError(cause);
                end
            catch
                % A reporting failure must not replace the output failure.
            end
        end
    end
    methods (Static, Hidden)
        function scopedRemove(group, name, output)
            if isvalid(group) && group.hasOutput(name) && isequal(group.getOutput(name),output)
                group.removeOutput(name);
            end
        end
    end
    methods (Static, Access = private)
        function failure = combine(failure, cause)
            if isempty(cause), return; end
            if isempty(failure), failure = cause; else, failure = addCause(failure,cause); end
        end
    end
end
