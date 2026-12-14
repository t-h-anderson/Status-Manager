classdef StatusManager < handle
    %STATUSMANAGER Singleton registry of named StatusManagerGroups.
    %
    % Each named group holds a Stack, views, and named file writers.
    % The "Default" group is created automatically on first access.
    %
    % Creating and clearing groups:
    %   smg = statusMgr.util.StatusManager.make()
    %   smg = statusMgr.util.StatusManager.make("MyGroup", PopupParent=fig, ...
    %             EnableCommandWindow=true, LogFolder="/logs")
    %   statusMgr.util.StatusManager.clear()           % remove all groups
    %   statusMgr.util.StatusManager.clear("MyGroup")  % remove one group
    %
    % Retrieving state (Type defaults to "Stack"):
    %   stack = statusMgr.util.StatusManager.get()
    %   stack = statusMgr.util.StatusManager.get("MyGroup")
    %   smg   = statusMgr.util.StatusManager.get(Type="StatusManagerGroup")
    %   views = statusMgr.util.StatusManager.get("MyGroup", Type="Views")
    %
    % Managing views:
    %   statusMgr.util.StatusManager.addPopup("MyGroup", Parent=fig)
    %   statusMgr.util.StatusManager.addCommandWindow("MyGroup")
    %   statusMgr.util.StatusManager.addFileLog("MyGroup", LogFolder="/logs")
    %   statusMgr.util.StatusManager.addView("MyGroup", existingView)
    %   statusMgr.util.StatusManager.removeView("MyGroup", idx)
    %
    % Writing result text:
    %   statusMgr.util.StatusManager.addFileWriter("MyGroup", "Results", Filename="results.txt")
    %   statusMgr.util.StatusManager.writeData("MyGroup", "Results", "one record")
    %   statusMgr.util.StatusManager.flushWriter("MyGroup", "Results")
    %   statusMgr.util.StatusManager.checkpointWriter("MyGroup", "Results")
    %   counts = statusMgr.util.StatusManager.writerStatistics("MyGroup", "Results")
    %   statusMgr.util.StatusManager.closeWriter("MyGroup", "Results")
    % The group owns its writers. Close explicitly to flush pending text;
    % clear/shutdown release writers and discard their pending text.
    %
    % Querying and removing views by class or instance:
    %   views   = statusMgr.util.StatusManager.findViews("MyGroup", Class="statusMgr.view.Popup")
    %   tf      = statusMgr.util.StatusManager.hasView("MyGroup", Class="statusMgr.view.Popup")
    %   statusMgr.util.StatusManager.removeViews("MyGroup", Class="statusMgr.view.Popup", Delete=true)
    %   statusMgr.util.StatusManager.removeViews("MyGroup", Instance=viewObj)
    %
    % Scoped registration (auto-removal via onCleanup):
    %   cleanup = statusMgr.util.StatusManager.addViewScoped("MyGroup", view);
    %   % ... when `cleanup` is cleared, the view is removed from the group.
    %
    % Ownership: a group owns the views it creates (make, addPopup,
    % addCommandWindow, addFileLog) and views added with
    % addViewScoped(..., Delete=true). Views passed to addView or
    % addViewScoped stay the caller's. Removing or clearing disconnects
    % views; only owned views are ever deleted. clear() never deletes a
    % Stack; shutdown() deletes the registered groups' stacks.
    %
    % Routing diagnostics from code without a stack handle:
    %   route = statusMgr.util.StatusManager.withStack(stack);
    %   statusMgr.util.StatusManager.warning("lib:id", "Retrying %s", f)
    %   statusMgr.util.StatusManager.reportError(exception)
    %   stack = statusMgr.util.StatusManager.currentStack()
    % Stack.run, runCancellable and invoke set the route for their call.
    %
    % Teardown and test isolation:
    %   statusMgr.util.StatusManager.shutdown()
    %   token = statusMgr.util.StatusManager.snapshot();   % hidden
    %   statusMgr.util.StatusManager.restore(token)        % hidden

    properties (Access = private)
        Routes (1,:) cell = {}
        RouteIds (1,:) string = string.empty(1,0)
        Groups (1,1) dictionary = configureDictionary("string", "statusMgr.util.StatusManagerGroup")
    end

    methods (Access = private)
        function releaseRoute(obj, id)
            if isvalid(obj)
                idx = obj.RouteIds == id;
                obj.Routes(idx) = [];
                obj.RouteIds(idx) = [];
            end
        end
        function obj = StatusManager()
            obj.Groups = configureDictionary("string", "statusMgr.util.StatusManagerGroup");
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

        function disconnectGroups(obj, retained)
            arguments
                obj
                retained = statusMgr.util.StatusManagerGroup.empty(1,0)
            end
            if ~isempty(obj) && isvalid(obj)
                groups = values(obj.Groups);
                for k = 1:numel(groups)
                    if isvalid(groups(k)) && ~any(groups(k) == retained)
                        groups(k).disposeWriters();
                        groups(k).disconnectViews();
                    end
                end
            end
        end

        function obj = instance(action)
            %INSTANCE Manage the persistent singleton.
            %   instance()        – get or create
            %   instance("peek")  – return current without creating (may be empty)
            %   instance(true)    – reset to a fresh instance
            %   instance(sm)      – restore to a specific StatusManager object
            %   instance([])      – clear the persistent (set to empty)
            persistent singleton

            if nargin == 0
                if isempty(singleton) || ~isvalid(singleton)
                    singleton = statusMgr.util.StatusManager();
                end
                obj = singleton;
                return
            end

            if isstring(action) && action == "peek"
                obj = singleton;  % may be empty; does not auto-create
                return
            end

            if islogical(action) && action
                singleton = statusMgr.util.StatusManager();
            elseif isa(action, 'statusMgr.util.StatusManager')
                singleton = action;
            elseif isempty(action)
                singleton = [];
            end
            obj = singleton;
        end

    end

    methods (Static, Hidden)

        function token = snapshot()
            %SNAPSHOT Capture the current singleton state for later restoration.
            %
            % Saves both the singleton handle and a copy of the Groups
            % dictionary (value type) so that group additions or removals
            % made during a test are fully undone by restore().
            %
            % Typical test setup:
            %   token = statusMgr.util.StatusManager.snapshot();
            %   testCase.addTeardown( ...
            %       @() statusMgr.util.StatusManager.restore(token));
            sm = statusMgr.util.StatusManager.instance("peek");
            if isempty(sm) || ~isvalid(sm)
                token = struct('hasInstance', false, 'instance', [], 'groups', []);
            else
                token = struct('hasInstance', true, 'instance', sm, 'groups', sm.Groups);
            end
        end

        function restore(token)
            %RESTORE Restore the singleton to a previously snapshotted state.
            %
            % The snapshotted groups' views are reconnected to their
            % stacks without replaying log entries. Groups created since
            % the snapshot are dropped and their views disconnected.
            current = statusMgr.util.StatusManager.instance("peek");
            retained = statusMgr.util.StatusManagerGroup.empty(1,0);
            if token.hasInstance && isvalid(token.instance)
                retained = values(token.groups);
            end
            statusMgr.util.StatusManager.disconnectGroups(current, retained);
            if ~token.hasInstance
                statusMgr.util.StatusManager.instance([]);
            elseif isvalid(token.instance)
                statusMgr.util.StatusManager.instance(token.instance);
                token.instance.Groups = token.groups;
                groups = values(token.groups);
                for k = 1:numel(groups)
                    if isvalid(groups(k))
                        groups(k).reconnectViews();
                    end
                end
            else
                statusMgr.util.StatusManager.instance([]);
            end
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
            stack = statusMgr.util.StatusManager.make("Default", EnableCommandWindow=true);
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
            %SHUTDOWN Dispose of every registered group without creating a replacement.
            %
            % Deletes owned views, disconnects the caller's views, and
            % deletes the groups' stacks. Groups already removed by clear()
            % are unaffected; whoever still holds them controls their
            % lifetime. Safe to call more than once.
            obj = statusMgr.util.StatusManager.instance("peek");
            statusMgr.util.StatusManager.instance([]);
            if isempty(obj) || ~isvalid(obj)
                return
            end
            groups = values(obj.Groups);
            for k = 1:numel(groups)
                group = groups(k);
                if isvalid(group)
                    stack = group.Stack;
                    % Group disposal detaches borrowed views and deletes only
                    % owned views before their stack is destroyed.
                    delete(group);
                    delete(stack);
                end
            end
            delete(obj);
        end


        function stack = make(name, nvp)
            %MAKE Return or create a named stack with groups attached.
            %
            % If the group already exists it is returned unchanged.
            % Construction arguments are only applied on first creation.
            % LogFolder=string(nan) (default) suppresses FileLog creation.
            arguments
                name                        (1,1) string  = "Default"
                nvp.PopupParent                           = []
                nvp.EnableCommandWindow     (1,1) logical = false
                nvp.LogFolder               (1,1) string  = string(nan)
            end

            obj = statusMgr.util.StatusManager.instance();

            if isKey(obj.Groups, name)
                smg = obj.Groups(name);
                stack = smg.Stack;
                return
            end

            smg = statusMgr.util.StatusManagerGroup();

            if ~isempty(nvp.PopupParent)
                smg.addView(statusMgr.view.Popup(nvp.PopupParent, smg.Stack), Owned=true);
            end
            if nvp.EnableCommandWindow
                smg.addView(statusMgr.view.CommandWindow(smg.Stack), Owned=true);
            end
            if ~ismissing(nvp.LogFolder)
                smg.addView(statusMgr.view.FileLog(smg.Stack, LogFolder=nvp.LogFolder), Owned=true);
            end

            obj.Groups(name) = smg;

            stack = smg.Stack;
        end

        function result = get(name, nvp)
            %GET Retrieve state from a named StatusManagerGroup.
            %
            % Returns the Stack by default. Use Type= to return the group
            % or its views. The "Default" group is created automatically if
            % it does not exist; all other names error if not found.
            arguments
                name     (1,1) string = "Default"
                nvp.Type (1,1) string ...
                    {mustBeMember(nvp.Type, ["Stack", "StatusManagerGroup", "Views"])} ...
                    = "Stack"
            end

            obj = statusMgr.util.StatusManager.instance();

            if name == "Default" && ~isKey(obj.Groups, name)
                statusMgr.util.StatusManager.make("Default");
            elseif ~isKey(obj.Groups, name)
                error("statusMgr:StatusManager:unknownGroup", ...
                    "No status manager named '%s'. Call StatusManager.make(" + name + ") first.", name);
            end

            smg = obj.Groups(name);

            switch nvp.Type
                case "Stack"
                    result = smg.Stack;
                case "StatusManagerGroup"
                    result = smg;
                case "Views"
                    result = smg.Views;
            end
        end

        function clear(name)
            %CLEAR Remove a group by name, or all groups if no name is given.
            %
            % The group's Stack is left untouched — callers may still hold
            % the handle returned by make(). All views are disconnected
            % immediately, closing any dialogs, progress bars or timers.
            % Owned views are deleted once the group is released, i.e. when
            % nothing else (a snapshot token, an addViewScoped cleanup, a
            % retained group handle) still refers to it; the caller's views
            % stay reusable. restore() reconnects a snapshotted group's
            % views. Use shutdown() to delete stacks too.
            % File writers are released immediately; pending text is discarded.
            % Call closeWriter before clearing to keep the final records.
            arguments
                name (1,1) string = string(nan)
            end

            obj = statusMgr.util.StatusManager.instance();
            if ismissing(name)
                statusMgr.util.StatusManager.disconnectGroups(obj);
                statusMgr.util.StatusManager.instance(true);
            elseif isKey(obj.Groups, name)
                group = obj.Groups(name);
                group.disposeWriters();
                group.disconnectViews();
                obj.Groups = remove(obj.Groups, name);
            else
                error("statusMgr:StatusManager:unknownGroup", ...
                    "No status manager named '%s'.", name);
            end
        end

        function addPopup(name, nvp)
            %ADDPOPUP Add a Popup view to a named status manager group.
            arguments
                name       (1,1) string = "Default"
                nvp.Parent               = []
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            smg.addView(statusMgr.view.Popup(nvp.Parent, smg.Stack), Owned=true);
        end

        function addCommandWindow(name)
            %ADDCOMMANDWINDOW Add a CommandWindow view to a named group.
            arguments
                name (1,1) string = "Default"
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            smg.addView(statusMgr.view.CommandWindow(smg.Stack), Owned=true);
        end

        function addFileLog(name, nvp)
            %ADDFILELOG Add a FileLog view to a named group.
            arguments
                name          (1,1) string                = "Default"
                nvp.LogFolder (1,1) string {mustBeFolder} = pwd
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            smg.addView(statusMgr.view.FileLog(smg.Stack, LogFolder=nvp.LogFolder), Owned=true);
        end

        function addFileWriter(name, writerName, options)
            %ADDFILEWRITER Create and open a buffered UTF-8 writer in a group.
            arguments
                name (1,1) string
                writerName (1,1) string
                options.Filename (1,1) string
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
                options.Mode (1,1) string {mustBeMember(options.Mode,["w","a"])} = "w"
                options.Identifier (1,1) string = "output:write"
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            group.addFileWriter(writerName,Filename=options.Filename,BufferLimit=options.BufferLimit, ...
                FlushInterval=options.FlushInterval,Mode=options.Mode,Identifier=options.Identifier);
        end

        function count = writeData(name, writerName, text)
            %WRITEDATA Send one text record to a group's named writer.
            arguments
                name (1,1) string
                writerName (1,1) string
                text (1,1) string
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            count = group.writeData(writerName,text);
        end

        function flushWriter(name, writerName)
            %FLUSHWRITER Write the named writer's pending records now.
            arguments
                name (1,1) string
                writerName (1,1) string
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            group.flushWriter(writerName);
        end

        function checkpointWriter(name, writerName)
            %CHECKPOINTWRITER Flush the named writer after its time interval.
            arguments
                name (1,1) string
                writerName (1,1) string
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            group.checkpointWriter(writerName);
        end

        function result = writerStatistics(name, writerName)
            %WRITERSTATISTICS Return the named writer's counters.
            arguments
                name (1,1) string
                writerName (1,1) string
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            result = group.writerStatistics(writerName);
        end

        function result = closeWriter(name, writerName)
            %CLOSEWRITER Flush and release the named writer, reporting errors.
            arguments
                name (1,1) string
                writerName (1,1) string
            end
            group = statusMgr.util.StatusManager.get(name,Type="StatusManagerGroup");
            result = group.closeWriter(writerName);
        end

        function addView(name, view)
            %ADDVIEW Add an existing view object to a named group.
            %
            % The view's Stack is updated to match the group's Stack. The
            % view stays the caller's: the group disconnects it on removal
            % but never deletes it.
            arguments
                name (1,1) string
                view (1,1) statusMgr.internal.view.StatusViewInterface
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            smg.addView(view);
        end

        function removeView(name, idx)
            %REMOVEVIEW Remove the view at position idx from a named group.
            %
            % A view the group created is deleted; a view added with
            % addView is disconnected and can be reused.
            arguments
                name (1,1) string
                idx  (1,1) double {mustBeInteger, mustBePositive}
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            smg.removeView(idx);
        end

        function views = findViews(name, nvp)
            %FINDVIEWS Return views in a named group matching Class/Instance.
            %   findViews("MyGroup", Class="statusMgr.view.Popup")
            %   findViews("MyGroup", Instance=viewObj)
            arguments
                name (1,1) string = "Default"
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            views = smg.findViews(Class=nvp.Class, Instance=nvp.Instance);
        end

        function tf = hasView(name, nvp)
            %HASVIEW True if a named group has a view matching Class/Instance.
            arguments
                name (1,1) string = "Default"
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            tf = smg.hasView(Class=nvp.Class, Instance=nvp.Instance);
        end

        function removed = removeViews(name, nvp)
            %REMOVEVIEWS Remove views matching Class/Instance from a group.
            %   removeViews("MyGroup", Class="statusMgr.view.Popup", Delete=true)
            %   removeViews("MyGroup", Instance=viewObj)
            % Removed views are disconnected and returned. Delete=true also
            % deletes them, whoever owns them.
            arguments
                name (1,1) string = "Default"
                nvp.Class (1,1) string = ""
                nvp.Instance statusMgr.internal.view.StatusViewInterface ...
                    {mustBeScalarOrEmpty} = ...
                    statusMgr.internal.view.StatusViewInterface.empty(1,0)
                nvp.Delete (1,1) logical = false
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            removed = smg.removeViews(Class=nvp.Class, Instance=nvp.Instance, Delete=nvp.Delete);
        end

        function cleanup = addViewScoped(name, view, nvp)
            %ADDVIEWSCOPED Add a view to a group; return a removal onCleanup.
            %   cleanup = addViewScoped("MyGroup", view);
            %   cleanup = addViewScoped("MyGroup", view, Delete=true);
            % Delete=true hands the view to the group, which deletes it on
            % scope exit or when the group is released.
            arguments
                name (1,1) string
                view (1,1) statusMgr.internal.view.StatusViewInterface
                nvp.Delete (1,1) logical = false
            end
            smg = statusMgr.util.StatusManager.get(name, Type="StatusManagerGroup");
            cleanup = smg.addViewScoped(view, Delete=nvp.Delete);
        end

    end

end
