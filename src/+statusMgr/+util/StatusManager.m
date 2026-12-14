classdef StatusManager < handle
    %StatusManager - Manage stacks and named outputs
    %   STACK = StatusManager.make(NAME) creates a group with a status stack.
    %   Add named outputs with addPopup, addCommandWindow, addFileLog,
    %   addFileWriter or addOutput. Names are unique within each group.
    %
    %   writeData accepts text for a named writer. closeOutput commits pending
    %   data and unregisters the output. removeOutput closes owned outputs and
    %   detaches borrowed observers. abortOutput discards pending data.
    %
    %   clear finishes groups while retaining stacks. shutdown also deletes
    %   their stacks. Both attempt all outputs and report finalization errors.
    %   isolate supplies a separate registry for tests without altering an app.
    properties (Access = private)
        Routes (1,:) cell = {}
        RouteIds (1,:) string = string.empty(1,0)
        Groups (1,1) dictionary = configureDictionary("string","statusMgr.util.StatusManagerGroup")
        Finalizing = false
    end
    methods (Access = private)
        function obj = StatusManager()
        end
        function releaseRoute(obj, id)
            if isvalid(obj)
                keep = obj.RouteIds ~= id;
                obj.RouteIds = obj.RouteIds(keep);
                obj.Routes = obj.Routes(keep);
            end
        end
        function assertActive(obj)
            if obj.Finalizing
                error("statusMgr:Output:Busy","The manager is finalizing its groups.");
            end
        end
        function finishGroups(obj, names, deleteStacks)
            obj.assertActive();
            for name = reshape(names,1,[])
                obj.Groups(name).checkIdle();
            end
            obj.Finalizing = true;
            cleanup = onCleanup(@() obj.endFinalization());
            failure = [];
            for name = reshape(names,1,[])
                group = obj.Groups(name);
                stack = group.Stack;
                try
                    group.closeAll();
                catch cause
                    failure = statusMgr.util.StatusManager.combine(failure,cause);
                end
                obj.Groups = remove(obj.Groups,name);
                delete(group);
                if deleteStacks, delete(stack); end
            end
            if ~isempty(failure), rethrow(failure); end
        end
        function endFinalization(obj)
            if isvalid(obj), obj.Finalizing = false; end
        end
    end
    methods
        function delete(obj)
            groups = values(obj.Groups);
            for k = 1:numel(groups)
                delete(groups(k));
            end
        end
    end
    methods (Static, Access = private)
        function obj = instance(action)
            persistent singleton
            if nargin == 0
                if isempty(singleton) || ~isvalid(singleton)
                    singleton = statusMgr.util.StatusManager();
                end
            elseif isstring(action) && action == "peek"
                obj = singleton;
                return
            else
                singleton = action;
            end
            obj = singleton;
        end
        function group = mutableGroup(name)
            obj = statusMgr.util.StatusManager.instance();
            obj.assertActive();
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
        end
        function registerCreated(group, name, output)
            try
                group.addOutput(name,output,Owned=true);
            catch cause
                delete(output);
                rethrow(cause);
            end
        end
        function restoreIsolation(previous)
            current = statusMgr.util.StatusManager.instance("peek");
            cleanup = onCleanup(@() statusMgr.util.StatusManager.restoreInstance(previous));
            if ~isempty(current) && isvalid(current) && ~isequal(current,previous)
                statusMgr.util.StatusManager.shutdown();
            end
        end
        function restoreInstance(previous)
            if ~isempty(previous) && ~isvalid(previous), previous = []; end
            statusMgr.util.StatusManager.instance(previous);
        end
        function failure = combine(failure, cause)
            if isempty(failure), failure = cause; else, failure = addCause(failure,cause); end
        end
    end
    methods (Static, Hidden)
        function cleanup = isolate()
            %isolate - Use a fresh registry until cleanup is released
            previous = statusMgr.util.StatusManager.instance("peek");
            statusMgr.util.StatusManager.instance(statusMgr.util.StatusManager());
            cleanup = onCleanup(@() statusMgr.util.StatusManager.restoreIsolation(previous));
        end
    end
    methods (Static)
        function cleanup = withStack(stack)
            %WITHSTACK Route synchronous library diagnostics to a stack.
            %
            %   route = statusMgr.util.StatusManager.withStack(stack);
            %
            % Keep cleanup alive for the scope; nested scopes restore their
            % caller's route, including when an exception unwinds the scope.
            arguments
                stack (1,1) statusMgr.Stack
            end
            obj = statusMgr.util.StatusManager.instance();
            id = statusMgr.util.uuid();
            obj.RouteIds(end+1) = id;
            obj.Routes{end+1} = stack;
            cleanup = onCleanup(@() obj.releaseRoute(id));
        end

        function stack = currentStack()
            %CURRENTSTACK The stack diagnostics are routed to.
            %
            % The innermost route whose stack is still valid, otherwise
            % the Default group's stack. A missing Default group is
            % created with a CommandWindow view.
            obj = statusMgr.util.StatusManager.instance();
            for k = numel(obj.Routes):-1:1
                if isvalid(obj.Routes{k})
                    stack = obj.Routes{k};
                    return
                end
            end
            if ~isKey(obj.Groups,"Default")
                stack = statusMgr.util.StatusManager.make("Default");
                statusMgr.util.StatusManager.addCommandWindow("Default","Diagnostics");
            else
                stack = statusMgr.util.StatusManager.get("Default");
            end
        end

        function checkpoint()
            %CHECKPOINT Check cancellation on the current diagnostics route.
            manager = statusMgr.util.StatusManager.instance("peek");
            if isempty(manager) || ~isvalid(manager) || isempty(manager.Routes)
                return
            end
            stack = manager.Routes{end};
            if ~isvalid(stack)
                error("statusMgr:cancelled","Operation was cancelled.");
            end
            stack.checkpoint();
        end

        function report(message,value)
            %REPORT - Publish progress on the current status stack
            %   REPORT(MESSAGE) displays MESSAGE with an activity indicator
            %   and checks enclosing cancellation scopes.
            %
            %   REPORT(MESSAGE,VALUE) also sets progress from zero to one.
            %   NaN displays an activity indicator.
            %
            %   See also statusMgr.Stack, checkpoint
            arguments
                message (1,1) string
                value (1,1) double = NaN
            end
            statusMgr.util.StatusManager.checkpoint();
            stack = statusMgr.util.StatusManager.currentStack();
            stack.report(message,value);
        end

        function rethrowCancellation(cause)
            %RETHROWCANCELLATION Let cancellation escape diagnostic catches.
            if string(cause.identifier) == "statusMgr:cancelled"
                rethrow(cause)
            end
        end

        function warning(identifier, message, varargin)
            %WARNING Publish a Warning status on the current route.
            %
            %   statusMgr.util.StatusManager.warning("lib:id", "Retrying %s", file)
            %
            % Format only when arguments are supplied, so a literal path
            % or percent sign in a message remains unchanged. No MATLAB
            % warning is issued, but MATLAB's warning state is honoured:
            % after warning("off", "lib:id") nothing is published, also
            % inside stack.invoke and run, which silence native warnings.
            if ~statusMgr.util.WarningCapture.isEnabled(identifier)
                return
            end
            if ~isempty(varargin)
                message = sprintf(message, varargin{:});
            end
            stack = statusMgr.util.StatusManager.currentStack();
            stack.addStatus("Warning", Identifier=identifier, ...
                Message=message, MessageShort=message);
        end

        function reportError(cause)
            %REPORTERROR Publish an Error status for an exception on the current route.
            %
            % Reporting does not rethrow; the caller still decides whether
            % to propagate the exception.
            stack = statusMgr.util.StatusManager.currentStack();
            stack.addError(cause);
        end

        function shutdown()
            %shutdown - Finish registered outputs and delete their stacks
            obj = statusMgr.util.StatusManager.instance("peek");
            if isempty(obj) || ~isvalid(obj), return; end
            groups = values(obj.Groups);
            for k = 1:numel(groups), groups(k).checkIdle(); end
            failure = [];
            try
                obj.finishGroups(keys(obj.Groups),true);
            catch cause
                failure = cause;
            end
            statusMgr.util.StatusManager.instance([]);
            delete(obj);
            if ~isempty(failure), rethrow(failure); end
        end
        function stack = make(name)
            %make - Return or create a group containing a stack
            arguments
                name (1,1) string = "Default"
            end
            obj = statusMgr.util.StatusManager.instance();
            obj.assertActive();
            if ~isKey(obj.Groups,name)
                obj.Groups(name) = statusMgr.util.StatusManagerGroup();
            end
            group = obj.Groups(name);
            stack = group.Stack;
        end
        function result = get(name, options)
            %get - Retrieve a group's stack or group handle
            arguments
                name (1,1) string = "Default"
                options.Type (1,1) string {mustBeMember(options.Type,["Stack","StatusManagerGroup"])} = "Stack"
            end
            obj = statusMgr.util.StatusManager.instance();
            if ~isKey(obj.Groups,name)
                if name ~= "Default"
                    error("statusMgr:StatusManager:unknownGroup","No group named '%s' exists. Call make first.",name);
                end
                statusMgr.util.StatusManager.make(name);
            end
            group = obj.Groups(name);
            if options.Type == "Stack", result = group.Stack; else, result = group; end
        end
        function clear(name)
            %clear - Finish outputs and unregister groups while retaining stacks
            arguments
                name (1,1) string = string(missing)
            end
            obj = statusMgr.util.StatusManager.instance();
            if ismissing(name)
                names = keys(obj.Groups);
            elseif isKey(obj.Groups,name)
                names = name;
            else
                error("statusMgr:StatusManager:unknownGroup","No group named '%s' exists.",name);
            end
            obj.finishGroups(names,false);
        end
        function addOutput(name, outputName, output, options)
            %addOutput - Register a caller-owned or explicitly owned output
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                output (1,1) statusMgr.output.Output
                options.Owned (1,1) logical = false
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.addOutput(outputName,output,Owned=options.Owned);
        end
        function output = getOutput(name, outputName)
            %getOutput - Retrieve a registered output by name
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            output = group.getOutput(outputName);
        end
        function outputs = findOutputs(name, options)
            %findOutputs - Find registered outputs by class or instance
            arguments
                name (1,1) string
                options.Class (1,1) string = ""
                options.Instance (1,:) statusMgr.output.Output {mustBeScalarOrEmpty} = statusMgr.output.Output.empty(1,0)
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            outputs = group.findOutputs(Class=options.Class,Instance=options.Instance);
        end
        function tf = hasOutput(name, outputName)
            %hasOutput - Check whether an output name is registered
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            tf = group.hasOutput(outputName);
        end
        function removeOutput(name, outputName)
            %removeOutput - Finish an owned output or detach a borrowed observer
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.removeOutput(outputName);
        end
        function value = closeOutput(name, outputName)
            %closeOutput - Explicitly close and unregister any output
            group = statusMgr.util.StatusManager.mutableGroup(name);
            value = group.closeOutput(outputName);
        end
        function abortOutput(name, outputName)
            %abortOutput - Discard pending data and unregister an output
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.abortOutput(outputName);
        end
        function cleanup = addOutputScoped(name, outputName, output, options)
            %addOutputScoped - Register an output for the lifetime of a cleanup
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                output (1,1) statusMgr.output.Output
                options.Owned (1,1) logical = false
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            cleanup = group.addOutputScoped(outputName,output,Owned=options.Owned);
        end
        function addCommandWindow(name, outputName, options)
            %addCommandWindow - Create and own a named terminal observer
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                options.ShowInfo (1,1) logical
                options.ShowWarnings (1,1) logical
                options.ShowErrors (1,1) logical
                options.ShowRunning (1,1) logical
                options.ShowSuccess (1,1) logical
                options.ShowIdle (1,1) logical
                options.HandleInputRequests (1,1) logical
                options.ShowRepeatedAsDots (1,1) logical
                options.IncludeIdentifiers (1,:) string
                options.ExcludeIdentifiers (1,:) string
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.assertNewOutputName(outputName);
            args = namedargs2cell(options);
            output = statusMgr.view.CommandWindow(group.Stack,args{:});
            statusMgr.util.StatusManager.registerCreated(group,outputName,output);
        end
        function addPopup(name, outputName, options)
            %addPopup - Create and own a named popup observer
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                options.Parent = []
                options.ShowInfo (1,1) logical
                options.ShowWarnings (1,1) logical
                options.ShowErrors (1,1) logical
                options.ShowRunning (1,1) logical
                options.ShowSuccess (1,1) logical
                options.ShowIdle (1,1) logical
                options.HandleInputRequests (1,1) logical
                options.IncludeIdentifiers (1,:) string
                options.ExcludeIdentifiers (1,:) string
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.assertNewOutputName(outputName);
            parent = options.Parent;
            args = namedargs2cell(rmfield(options,"Parent"));
            output = statusMgr.view.Popup(parent,group.Stack,args{:});
            statusMgr.util.StatusManager.registerCreated(group,outputName,output);
        end
        function addFileLog(name, outputName, options)
            %addFileLog - Create and own a named status log
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                options.LogFolder (1,1) string {mustBeFolder} = pwd
                options.LogFilename (1,1) string
                options.Format (1,1) string {mustBeMember(options.Format,["text","json-lines"])}
                options.MaxBytes (1,1) double {mustBePositive}
                options.IncludeTimestamp (1,1) logical
                options.IncludeUser (1,1) logical
                options.IncludeIdentifier (1,1) logical
                options.IncludeValue (1,1) logical
                options.ShowInfo (1,1) logical
                options.ShowWarnings (1,1) logical
                options.ShowErrors (1,1) logical
                options.ShowRunning (1,1) logical
                options.ShowSuccess (1,1) logical
                options.ShowIdle (1,1) logical
                options.HandleInputRequests (1,1) logical
                options.IncludeIdentifiers (1,:) string
                options.ExcludeIdentifiers (1,:) string
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.assertNewOutputName(outputName);
            args = namedargs2cell(options);
            output = statusMgr.view.FileLog(group.Stack,args{:});
            statusMgr.util.StatusManager.registerCreated(group,outputName,output);
        end
        function addFileWriter(name, outputName, options)
            %addFileWriter - Create and own a named buffered UTF-8 writer
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                options.Filename {mustBeTextScalar,mustBeNonmissing}
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
                options.Mode (1,1) string {mustBeMember(options.Mode,["w","a"])} = "w"
                options.Identifier (1,1) string = "output:write"
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.addFileWriter(outputName,Filename=options.Filename,BufferLimit=options.BufferLimit, ...
                FlushInterval=options.FlushInterval,Mode=options.Mode,Identifier=options.Identifier);
        end
        function count = writeData(name, outputName, text)
            %writeData - Accept a scalar text record for a named writer
            arguments
                name (1,1) string
                outputName {mustBeTextScalar,mustBeNonmissing}
                text {mustBeTextScalar,mustBeNonmissing}
            end
            group = statusMgr.util.StatusManager.mutableGroup(name);
            count = group.writeData(outputName,text);
        end
        function flushOutput(name, outputName)
            %flushOutput - Flush a named text writer
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.flushOutput(outputName);
        end
        function checkpointOutput(name, outputName)
            %checkpointOutput - Check a named writer's flush interval
            group = statusMgr.util.StatusManager.mutableGroup(name);
            group.checkpointOutput(outputName);
        end
        function value = outputStatistics(name, outputName)
            %outputStatistics - Read a named text writer's counters
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            value = group.outputStatistics(outputName);
        end
    end
end