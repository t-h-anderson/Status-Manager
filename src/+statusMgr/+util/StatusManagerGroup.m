classdef StatusManagerGroup < handle
    %STATUSMANAGERGROUP A status stack, views, and named file writers.
    %
    % Managed by statusMgr.util.StatusManager; not intended for direct use.
    %
    % All views in the group are connected to the same Stack. Adding a view
    % (including an existing one) re-connects it to this group's Stack.
    %
    % Ownership: views added with Owned=true (as StatusManager does for
    % views it creates) are deleted when removed or when the group is
    % deleted. Other views are only disconnected (setStack([])) and can be
    % reused. Deleting the group never deletes its Stack.
    % Named file writers belong to the group. Explicit close flushes them;
    % clearing or deleting the group releases them and discards pending data.

    properties (SetAccess = protected)
        Stack
        Views (1,:) statusMgr.internal.view.StatusViewInterface = ...
            statusMgr.internal.view.StatusViewInterface.empty(1,0)
        Writers (1,1) dictionary = configureDictionary("string", "cell")
    end

    properties (Access = private)
        % Parallel to Views: true for views the group created or was
        % handed ownership of. Only owned views are deleted with the group.
        IsOwned (1,:) logical = false(1,0)
    end

    methods
        function delete(obj)
            % Release owned writers and views. The Stack is left untouched:
            % callers may still hold the handle returned by make(). Use
            % StatusManager.shutdown() to destroy stacks explicitly.
            failure = [];
            try
                obj.disposeWriters();
            catch cause
                failure = cause;
            end
            obj.disconnectViews();
            owned = obj.Views(obj.IsOwned);
            delete(owned(isvalid(owned)));
            if ~isempty(failure), rethrow(failure); end
        end


        function disconnectViews(obj)
            %DISCONNECTVIEWS Detach views still bound to this group's Stack.
            % Keeps the handles so reconnectViews (used by restore) can
            % rebind them, but stops their listeners and active displays.
            % Views since rebound to another stack are left alone.
            for view = obj.Views
                if isvalid(view) && isequal(view.Stack, obj.Stack)
                    view.setStack(statusMgr.Stack.empty(1,0));
                end
            end
        end

        function reconnectViews(obj)
            %RECONNECTVIEWS Rebind disconnected views to this group's Stack.
            for view = obj.Views
                if isvalid(view) && isempty(view.Stack)
                    view.setStack(obj.Stack);
                end
            end
        end

        function obj = StatusManagerGroup()
            obj.Stack = statusMgr.Stack();
        end

        function addFileWriter(obj, name, options)
            %ADDFILEWRITER Create and open a named buffered UTF-8 writer.
            arguments
                obj (1,1)
                name (1,1) string
                options.Filename (1,1) string
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
                options.Mode (1,1) string {mustBeMember(options.Mode,["w","a"])} = "w"
                options.Identifier (1,1) string = "output:write"
            end
            obj.checkWriterName(name);
            writer = statusMgr.internal.BufferedOutputWriter(options.Filename, ...
                BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval);
            try
                writer.open(options.Mode);
                obj.addWriter(name,writer,Identifier=options.Identifier);
            catch failure
                delete(writer);
                obj.reportWriteFailure(failure);
                rethrow(failure);
            end
        end

        function addWriter(obj, name, writer, options)
            %ADDWRITER Take ownership of an open writer and report its batches.
            arguments
                obj (1,1)
                name (1,1) string
                writer (1,1) statusMgr.internal.BufferedOutputWriter
                options.Identifier (1,1) string = "output:write"
            end
            obj.checkWriterName(name);
            if ~writer.IsOpen
                error("statusMgr:StatusManagerGroup:closedWriter","Open the writer before registering it.");
            end
            if any(cellfun(@(existing) existing == writer,values(obj.Writers)))
                error("statusMgr:StatusManagerGroup:registeredWriter","The writer already belongs to this group.");
            end
            if ~isempty(writer.WriteFcn)
                error("statusMgr:StatusManagerGroup:managedWriter","The writer already has a batch-write callback.");
            end
            weakGroup = matlab.lang.WeakReference(obj);
            writer.WriteFcn = @(action,count) statusMgr.util.StatusManagerGroup.writeWithStatus( ...
                weakGroup,name,options.Identifier,action,count);
            obj.Writers{name} = writer;
        end

        function count = writeData(obj, name, text)
            %WRITEDATA Send one record of text to a named writer.
            arguments
                obj (1,1)
                name (1,1) string
                text (1,1) string
            end
            writer = obj.getWriter(name);
            count = writer.writeText(text);
        end

        function flushWriter(obj, name)
            %FLUSHWRITER Write all pending records now.
            arguments
                obj (1,1)
                name (1,1) string
            end
            writer = obj.getWriter(name);
            writer.flush();
        end

        function checkpointWriter(obj, name)
            %CHECKPOINTWRITER Flush if the writer's interval has elapsed.
            arguments
                obj (1,1)
                name (1,1) string
            end
            writer = obj.getWriter(name);
            writer.checkpoint();
        end

        function result = writerStatistics(obj, name)
            %WRITERSTATISTICS Return record, byte and file-write counters.
            arguments
                obj (1,1)
                name (1,1) string
            end
            writer = obj.getWriter(name);
            result = writer.statistics();
        end

        function result = closeWriter(obj, name)
            %CLOSEWRITER Flush, release and unregister a named writer.
            arguments
                obj (1,1)
                name (1,1) string
            end
            writer = obj.getWriter(name);
            obj.Writers = remove(obj.Writers,name);
            cleanup = onCleanup(@() delete(writer));
            try
                writer.close();
            catch failure
                obj.reportWriteFailure(failure);
                rethrow(failure);
            end
            result = writer.statistics();
        end

        function disposeWriters(obj)
            %DISPOSEWRITERS Release every writer without flushing pending data.
            writers = values(obj.Writers);
            obj.Writers = configureDictionary("string", "cell");
            failure = [];
            for k = 1:numel(writers)
                try
                    delete(writers{k});
                catch cause
                    if isempty(failure)
                        failure = cause;
                    else
                        failure = addCause(failure,cause);
                    end
                end
            end
            if ~isempty(failure), rethrow(failure); end
        end

        function addView(obj, view, nvp)
            %ADDVIEW Connect view to this group's Stack and register it.
            %   group.addView(view)              % caller keeps ownership
            %   group.addView(view, Owned=true)  % deleted with the group
            arguments
                obj  (1,1)
                view (1,1) statusMgr.internal.view.StatusViewInterface
                nvp.Owned (1,1) logical = false
            end
            view.setStack(obj.Stack);
            obj.Views = [obj.Views, view];
            obj.IsOwned = [obj.IsOwned, nvp.Owned];
        end

        function removeView(obj, idx)
            %REMOVEVIEW Remove the view at position idx.
            % Views the group owns are deleted; borrowed views are only
            % detached from the group, so the caller can reuse them.
            arguments
                obj (1,1)
                idx (1,1) double {mustBeInteger, mustBePositive}
            end
            if idx > numel(obj.Views)
                error("statusMgr:StatusManagerGroup:indexOutOfRange", ...
                    "View index %d exceeds number of views (%d).", ...
                    idx, numel(obj.Views));
            end
            view = obj.Views(idx);
            owned = obj.IsOwned(idx);
            obj.Views(idx) = [];
            obj.IsOwned(idx) = [];
            if isvalid(view) && isequal(view.Stack, obj.Stack)
                view.setStack(statusMgr.Stack.empty(1,0));
            end
            if owned
                delete(view);
            end
        end

        function views = findViews(obj, nvp)
            %FINDVIEWS Return views matching a class name and/or instance.
            %   group.findViews(Class="statusMgr.view.Popup")
            %   group.findViews(Instance=viewObj)
            %   group.findViews()  % every view in the group
            % Class matching uses isa, so subclasses match too. When both
            % Class and Instance are given a view must satisfy both.
            arguments
                obj (1,1)
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
            end
            views = obj.Views(obj.matchMask(nvp.Class, nvp.Instance));
        end

        function tf = hasView(obj, nvp)
            %HASVIEW True if any view matches the class name and/or instance.
            arguments
                obj (1,1)
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
            end
            tf = any(obj.matchMask(nvp.Class, nvp.Instance));
        end

        function removed = removeViews(obj, nvp)
            %REMOVEVIEWS Remove views matching a class name and/or instance.
            %   group.removeViews(Class="statusMgr.view.Popup")
            %   group.removeViews(Instance=viewObj)
            %   group.removeViews(Class="...", Delete=true)  % also delete
            % At least one of Class/Instance must be supplied, to guard
            % against accidentally clearing every view. Delete=true deletes
            % the removed view objects (ownership is explicit). Returns the
            % removed views.
            arguments
                obj (1,1)
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
                nvp.Delete (1,1) logical = false
            end
            if nvp.Class == "" && isempty(nvp.Instance)
                error("statusMgr:StatusManagerGroup:noMatchCriteria", ...
                    "removeViews requires a Class and/or Instance to match; " + ...
                    "refusing to remove every view.");
            end
            mask = obj.matchMask(nvp.Class, nvp.Instance);
            % Logical-mask deletion removes matches in one shot, avoiding
            % the index-shifting that reverse-order looping guards against.
            removed = obj.Views(mask);
            obj.Views(mask) = [];
            obj.IsOwned(mask) = [];
            for view = removed
                if isvalid(view) && isequal(view.Stack, obj.Stack)
                    view.setStack(statusMgr.Stack.empty(1,0));
                end
            end
            if nvp.Delete
                delete(removed);
            end
        end

        function cleanup = addViewScoped(obj, view, nvp)
            %ADDVIEWSCOPED Add a view and return an onCleanup that removes it.
            %   cleanup = group.addViewScoped(view);
            %   cleanup = group.addViewScoped(view, Delete=true);
            % The view is connected to this group's Stack (like addView).
            % When the returned onCleanup is destroyed (cleared or goes out
            % of scope) only that view instance is removed from the group;
            % Delete=true also deletes the view object itself.
            arguments
                obj (1,1)
                view (1,1) statusMgr.internal.view.StatusViewInterface
                nvp.Delete (1,1) logical = false
            end
            obj.addView(view, Owned=nvp.Delete);
            doDelete = nvp.Delete;
            cleanup = onCleanup(@() ...
                statusMgr.util.StatusManagerGroup.scopedRemove(obj, view, doDelete));
        end

    end

    methods (Access = private)

        function checkWriterName(obj, name)
            if strlength(name) == 0
                error("statusMgr:StatusManagerGroup:emptyWriterName","A writer name cannot be empty.");
            end
            if isKey(obj.Writers,name)
                error("statusMgr:StatusManagerGroup:duplicateWriter","Writer '%s' already exists.",name);
            end
        end

        function writer = getWriter(obj, name)
            if ~isKey(obj.Writers,name)
                error("statusMgr:StatusManagerGroup:unknownWriter","No writer named '%s' exists in this group.",name);
            end
            writer = obj.Writers{name};
        end

        function reportWriteFailure(obj, failure)
            if ~isempty(obj.Stack) && isvalid(obj.Stack)
                try
                    current = obj.Stack.CurrentStatus;
                    if current.Type == statusMgr.StatusType.Error && isequal(current.Data,failure)
                        return
                    end
                    obj.Stack.addError(failure);
                catch
                    % Preserve the file error if reporting also fails.
                end
            end
        end

        function mask = matchMask(obj, className, instance)
            % Row logical mask over obj.Views. A view matches when it
            % satisfies every supplied criterion (AND). No criteria => all.
            n = numel(obj.Views);
            mask = true(1, n);
            for i = 1:n
                v = obj.Views(i);
                if className ~= "" && ~isa(v, className)
                    mask(i) = false;
                elseif ~isempty(instance) && v ~= instance
                    mask(i) = false;
                end
            end
        end

    end

    methods (Static, Hidden)

        function writeWithStatus(weakGroup, name, identifier, action, count)
            % Wrap the direct file operation. Status events carry no file data.
            group = weakGroup.Handle;
            if isempty(group) || ~isvalid(group) || ~isvalid(group.Stack)
                action();
                return
            end
            stack = group.Stack;
            status = stack.addStatus("Running", ...
                Message="Writing " + count + " result bytes to " + name,Identifier=identifier);
            cleanup = onCleanup(@() statusMgr.util.StatusManagerGroup.finishWriting(stack,status));
            failure = [];
            try
                action();
            catch cause
                failure = cause;
            end
            try
                statusMgr.util.StatusManagerGroup.finishWriting(stack,status);
            catch cause
                if isempty(failure)
                    failure = cause;
                else
                    failure = addCause(failure,cause);
                end
            end
            if ~isempty(failure)
                group.reportWriteFailure(failure);
                rethrow(failure);
            end
        end

    end

    methods (Static, Access = private)

        function finishWriting(stack, status)
            if isvalid(stack) && isvalid(status) && ~status.IsComplete
                stack.removeStatus(status);
            end
        end

        function scopedRemove(group, view, doDelete)
            % Teardown for addViewScoped's onCleanup. Detach the view from
            % the group if the group is still alive, then honour the
            % explicit Delete request regardless of the group's state.
            if isvalid(group)
                group.removeViews(Instance=view);
            end
            if doDelete && isvalid(view)
                delete(view);
            end
        end

    end

end
