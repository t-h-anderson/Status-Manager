classdef BufferedStatusWriter < statusMgr.internal.BufferedOutputWriter
    %BUFFEREDSTATUSWRITER Batch result text before publishing status updates.
    %   writer = statusMgr.util.BufferedStatusWriter("results.txt",Stack=stack)
    %   writer.open();
    %   writer.fprintf('%d %.8e\n',1,0.25);
    %   writer.close();
    %
    % Records are preserved in order as UTF-8 bytes. A batch is published at
    % BufferLimit (default 256 KiB), the next output/checkpoint after
    % FlushInterval (default one second), or flush/close. The owned file view
    % writes each batch synchronously, without a second buffer. Time checks
    % do not run during a long calculation without checkpoints.
    %
    % Stack is optional; a private stack is created when omitted. Only the
    % writer's own status is removed on close. A supplied stack is never
    % deleted. IsVisible=false by default keeps result batches out of other
    % display views; the file view still writes their exact bytes.
    %
    % Explicit close flushes pending output and reports write failures.
    % Deletion releases resources and discards pending output. Call close
    % on handled errors too when the partial report must be preserved.
    properties (SetAccess = private)
        Stack = []
        View = []
        Status = []
        PublicationCount = 0
    end
    properties (Access = private)
        OwnsStack = false
        Identifier
        StatusVisible
    end
    methods
        function obj = BufferedStatusWriter(filename, options)
            arguments
                filename (1,1) string
                options.Stack (1,:) statusMgr.Stack {mustBeScalarOrEmpty} = statusMgr.Stack.empty(1,0)
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
                options.Identifier (1,1) string = "output:batch"
                options.IsVisible (1,1) logical = false
            end
            obj@statusMgr.internal.BufferedOutputWriter(filename, ...
                BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval);
            obj.Stack = options.Stack;
            if isempty(obj.Stack)
                obj.Stack = statusMgr.Stack;
                obj.OwnsStack = true;
            end
            obj.Identifier = options.Identifier;
            obj.StatusVisible = options.IsVisible;
            obj.View = statusMgr.view.BufferedFileWriter(obj.Stack,obj);
        end
        function writePublishedBatch(obj, bytes)
            % The file view calls this during the status notification.
            obj.writeFileBytes(bytes);
        end
        function value = statistics(obj)
            value = statistics@statusMgr.internal.BufferedOutputWriter(obj);
            value.PublicationCount = obj.PublicationCount;
        end
        function close(obj)
            try
                close@statusMgr.internal.BufferedOutputWriter(obj);
            catch failure
                try
                    obj.removeOwnedStatus();
                catch cleanupFailure
                    failure = addCause(failure,cleanupFailure);
                end
                rethrow(failure);
            end
            obj.removeOwnedStatus();
        end
        function delete(obj)
            if ~isempty(obj.View) && isvalid(obj.View), delete(obj.View); end
            try
                obj.removeOwnedStatus();
            catch
                % Teardown must still release the file and any owned stack.
            end
            if obj.OwnsStack && ~isempty(obj.Stack) && isvalid(obj.Stack), delete(obj.Stack); end
        end
    end
    methods (Access = protected)
        function writeBytes(obj, bytes)
            obj.View.throwIfFailed();
            expectedWrites = obj.WriteCount + 1;
            message = "Writing " + numel(bytes) + " result bytes";
            obj.PublicationCount = obj.PublicationCount + 1;
            if isempty(obj.Status) || ~isvalid(obj.Status) || obj.Status.IsComplete
                % Assign before notifying, so the view can identify this stream.
                obj.Status = statusMgr.Status("Running",message,Data=bytes, ...
                    Identifier=obj.Identifier,IsVisible=obj.StatusVisible);
                obj.Stack.add(obj.Status);
            else
                obj.Status.updateData(bytes);
                obj.Stack.updateStatus(obj.Status,Message=message);
            end
            obj.View.throwIfFailed();
            if obj.WriteCount ~= expectedWrites
                error("statusMgr:BufferedStatusWriter:Delivery", ...
                    "The file view did not write exactly one result batch.");
            end
        end
    end
    methods (Access = private)
        function removeOwnedStatus(obj)
            status = obj.Status;
            obj.Status = [];
            if ~isempty(status) && isvalid(status) && ~status.IsComplete ...
                    && ~isempty(obj.Stack) && isvalid(obj.Stack)
                obj.Stack.removeStatus(status);
            end
        end
    end
end
