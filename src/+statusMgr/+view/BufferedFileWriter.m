classdef BufferedFileWriter < statusMgr.internal.view.StatusViewInterface
    %BUFFEREDFILEWRITER Write a BufferedStatusWriter's byte batches immediately.
    % Created and owned by statusMgr.util.BufferedStatusWriter. Unlike a
    % decorated FileLog, this view preserves the original result bytes. It
    % accepts only its owner's statuses, including hidden/suppressed batches.
    % Refresh and elapsed-time events never repeat a write.
    properties (SetAccess = protected)
        Stack = statusMgr.Stack.empty(1,0)
    end
    properties (SetAccess = private)
        Failure = []
    end
    properties (Dependent, SetAccess = private)
        Writer
    end
    properties (Access = private)
        WriterReference
        StackListener = event.listener.empty(1,0)
    end
    methods
        function obj = BufferedFileWriter(stack, writer)
            obj.WriterReference = matlab.lang.WeakReference(writer);
            obj.setStack(stack);
        end
        function writer = get.Writer(obj)
            writer = obj.WriterReference.Handle;
        end
        function tf = isVisible(obj)
            writer = obj.Writer;
            tf = ~isempty(writer) && isvalid(writer) && writer.IsOpen;
        end
        function throwIfFailed(obj)
            if ~isempty(obj.Failure), rethrow(obj.Failure); end
            if isempty(obj.Stack) || ~isvalid(obj.Stack)
                error("statusMgr:BufferedFileWriter:Disconnected", ...
                    "The result file view is disconnected from its status stack.");
            end
        end
        function setStack(obj, stack)
            arguments
                obj
                stack {mustBeScalarOrEmpty}
            end
            writer = obj.Writer;
            if isempty(stack), stack = statusMgr.Stack.empty(1,0); end
            if ~isempty(stack) && ~isequal(stack,writer.Stack)
                error("statusMgr:BufferedFileWriter:Stack", ...
                    "The file view must observe its writer's stack.");
            end
            delete(obj.StackListener);
            obj.StackListener = event.listener.empty(1,0);
            obj.Stack = stack;
            if ~isempty(stack)
                weakView = matlab.lang.WeakReference(obj);
                obj.StackListener = listener(stack,"StatusUpdated", ...
                    @(~,event) statusMgr.view.BufferedFileWriter.receiveFromWeak(weakView,event));
            end
        end
        function delete(obj)
            delete(obj.StackListener);
        end
    end
    methods (Access = private)
        function receiveBatch(obj, event)
            if ~isempty(obj.Failure) || event.Change == "Refresh" || event.IsElapsedRefresh, return; end
            writer = obj.Writer;
            if isempty(writer) || ~isvalid(writer) || isempty(writer.Status) || ~isvalid(writer.Status) ...
                    || event.Status ~= writer.Status
                return
            end
            try
                writer.writePublishedBatch(event.Status.Data);
            catch failure
                % MATLAB listener errors may become warnings. Save and rethrow
                % through the publishing writer before it discards the buffer.
                obj.Failure = failure;
            end
        end
    end
    methods (Static, Hidden)
        function receiveFromWeak(weakView, event)
            view = weakView.Handle;
            if ~isempty(view) && isvalid(view), view.receiveBatch(event); end
        end
    end
end
