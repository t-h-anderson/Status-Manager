classdef Status < matlab.mixin.SetGet
    %STATUS settings for models
   
    properties (SetAccess = protected)
        Identifier (1,1) string = "" % Semantic identified, for filtering/suppression
        Type (1,1) statusMgr.StatusType = statusMgr.StatusType.Idle
        % Message is the canonical text. Views render Message by default;
        % MessageShort is an optional shorter form that views with limited
        % space may prefer (e.g. the StatusBar's inline alert label, or a
        % Popup alert). When MessageShort is unset (the string(NaN)
        % default) those views fall back to Message, so always populate
        % Message and only set MessageShort when a condensed label helps.
        Message (1,1) string = ""
        Title (1,1) string = ""
        MessageShort (1,1) string = string(NaN)
        Value (1,1) double = NaN
        Data = [] % Pocket to store data
        Timestamp (1,1) datetime
        User (1,1) string = ""

        IsTemporary (1,1) logical = false % Remove when next status added
        CompletionFcn (1,:) function_handle {mustBeScalarOrEmpty}
    end

    properties (SetAccess = protected, SetObservable)
        % SetObservable so callers can use `waitfor(status, 'IsComplete', true)`
        % to block until the status is resolved (completed externally or by
        % an input view supplying a value).
        IsComplete (1,1) logical = false
    end

    properties (SetObservable)
        IsVisible (1,1) logical = true
    end

    properties (SetAccess = protected, Hidden)
        ID (1,1) string = "" % unique ID
    end

    events (NotifyAccess = protected)
        Completed % When the status is removed/cleared
    end

    methods
        function obj = Status(condition, message, nvp)
            %STATUS Construct an instance of this class

            arguments
                condition (1,1) statusMgr.StatusType = statusMgr.StatusType.Idle
                message (1,1) string = ""
                nvp.Title (1,1) string = ""
                nvp.Identifier (1,1) string = ""
                nvp.Value (1,1) double = NaN
                nvp.IsVisible (1,1) logical = true
                nvp.IsTemporary (1,1) logical = false
                nvp.Data
                nvp.MessageShort (1,1) string = string(NaN)
                nvp.CompletionFcn (1,:) function_handle {mustBeScalarOrEmpty} = function_handle.empty(1,0)
            end

            % Random string for ID
            obj.ID = statusMgr.util.uuid();

            % Capture who and when the status was created.
            obj.Timestamp = datetime("now");
            user = getenv("USER");
            if isempty(user)
                user = getenv("USERNAME");
            end
            obj.User = string(user);

            obj.Type = condition;
            obj.Message = message;
            set(obj, nvp);
        end

        function updateMessage(objs, message)
            arguments
                objs (1,:) statusMgr.Status
                message (1,1) string
            end
            [objs.Message] = deal(message);
        end

        function updateValue(objs, value)
            arguments
                objs (1,:) statusMgr.Status
                value (1,1) double
            end
            [objs.Value] = deal(value);
        end

        function updateData(objs, data)
            arguments
                objs (1,:) statusMgr.Status
                data
            end
            [objs.Data] = deal(data);
        end

        function transitionInputState(obj, newType, value)
            % Transition status type for the input request protocol.
            % RequestingInput -> AwaitingInput -> ValueSupplied
            arguments
                obj (1,1) statusMgr.Status
                newType (1,1) statusMgr.StatusType
                value (1,1) string = ""
            end
            validTargets = [statusMgr.StatusType.AwaitingInput, statusMgr.StatusType.ValueSupplied];
            if ~ismember(newType, validTargets)
                error("statusMgr:Status:invalidTransition", ...
                    "transitionInputState only accepts AwaitingInput or ValueSupplied.");
            end
            obj.Type = newType;
            if newType == statusMgr.StatusType.ValueSupplied
                obj.Message = value;
                % Setting IsComplete (which is SetObservable) unblocks any
                % `waitfor` in Stack.requestInput. We deliberately do NOT
                % go through complete(), because that would fire the
                % "Completed" event and trigger Stack.onStatusCompleted to
                % remove the status — the caller's onCleanup already does
                % that, and double-removal is harmless but noisy.
                obj.IsComplete = true;
            end
        end

        function throwIfComplete(obj, identifier, message)
            % Convenience for cancellable user code that prefers error-
            % style propagation. Raises an MException if IsComplete is
            % true. Default identifier mirrors the cancellation idiom:
            %
            %   stack.runCancellable(@(status) work(status));
            %
            %   function work(status)
            %       for i = 1:N
            %           status.throwIfComplete();   % bails out if cancelled
            %           % ...
            %       end
            %   end
            arguments
                obj (1,1) statusMgr.Status
                identifier (1,1) string = "statusMgr:cancelled"
                message (1,1) string = "Operation was cancelled."
            end
            if obj.IsComplete
                error(identifier, message);
            end
        end

        function complete(objs)
            % Mark statuses complete, run their CompletionFcn and raise
            % Completed (stacks remove them in response). Statuses that
            % are already complete are skipped. Every callback runs and
            % Completed is raised even if a callback throws; the first
            % failure is then rethrown with any others as causes.
            idx = ~[objs.IsComplete];
            toComplete = (objs(idx));

            if ~isempty(toComplete)
                [toComplete.IsComplete] = deal(true);

                % Finish every callback and notify observers even if one
                % callback fails. Otherwise completed statuses strand UI
                % resources on the stack and cannot be completed again.
                failure = MException.empty(0,1);
                for i = 1:numel(toComplete)
                    this = toComplete(i);
                    try
                        if isvalid(this) && ~isempty(this.CompletionFcn)
                            this.CompletionFcn(this);
                        end
                    catch cause
                        if isempty(failure)
                            failure = cause;
                        else
                            failure = addCause(failure, cause);
                        end
                    end
                end

                remaining = toComplete(isvalid(toComplete));
                if ~isempty(remaining)
                    notify(remaining, "Completed");
                end
                if ~isempty(failure)
                    rethrow(failure);
                end
            end
        end

        function tbl = table(objs)
            % Materialise an array of Status handles into a snapshot
            % table. Each row captures the field values at call time;
            % later mutation of the underlying Status (e.g. an input
            % request transitioning Type / Message) does not change
            % the row, which is the contract callers like RecordingView
            % rely on.

            if isempty(objs)
                % CSL expansion on an empty array drops type info
                % (e.g. [objs.IsVisible] -> double []), so seed the
                % schema explicitly. Keeps vertcat with later non-
                % empty rows from coercing column types.
                tbl = table( ...
                    'Size', [0 13], ...
                    'VariableTypes', {'string','string','string', ...
                        'datetime','string','logical','string', ...
                        'string','string','double','cell','logical', ...
                        'logical'}, ...
                    'VariableNames', {'ID','Identifier','Title', ...
                        'Timestamp','User','IsVisible','Type', ...
                        'Message','MessageShort','Value','Data', ...
                        'IsTemporary','IsComplete'});
                return
            end

            statusIDs = string([objs.ID])';
            identifiers = string([objs.Identifier])';
            titles = string([objs.Title])';
            timestamps = [objs.Timestamp]';
            users = string([objs.User])';
            visibility = [objs.IsVisible]';
            types = string([objs.Type])';
            messages = string([objs.Message])';
            shortMessages = string([objs.MessageShort])';
            values = [objs.Value]';
            statusData = {objs.Data}';
            temporaryFlags = [objs.IsTemporary]';
            completeFlags = [objs.IsComplete]';

            tbl = table(statusIDs,identifiers,titles,timestamps,users, ...
                visibility,types,messages,shortMessages,values,statusData, ...
                temporaryFlags,completeFlags,VariableNames={'ID','Identifier', ...
                'Title','Timestamp','User','IsVisible','Type','Message', ...
                'MessageShort','Value','Data','IsTemporary','IsComplete'});
        end

        function delete(objs)
            % Per-element teardown of a Status array.
            %
            % MATLAB destroys handle arrays in two phases when the
            % destruction is triggered by property/scope cleanup (e.g.
            % a Stack being deleted releases its Statuses property):
            %
            %   1. Every element of the array is pre-marked invalid.
            %   2. This user-defined delete runs.
            %   3. The underlying memory is reclaimed.
            %
            % Between (1) and (3) the property storage is still readable
            % (so `objs(i).IsComplete` works) but `isvalid(objs(i))`
            % already returns false, and any *batched* access like
            % `[objs.IsComplete]` throws — gathering across the array
            % trips the invalid-handle check on the first dead element
            % and aborts the whole expression. We therefore iterate
            % element by element with a try/catch so one torn-down
            % sibling cannot prevent cleanup of the rest.
            for i = 1:numel(objs)
                try
                    if ~objs(i).IsComplete
                        notify(objs(i), "Completed");
                    end
                catch
                    % Element fully torn down — nothing left to notify.
                end
            end
        end

        function val = get.MessageShort(obj)
            if ismissing(obj.MessageShort)
                val = obj.Message;
            else
                val = obj.MessageShort;
            end
        end

    end % methods

end % classdef

