classdef (Sealed) WriteContext < handle
    %WRITECONTEXT Observe a direct batch write without controlling delivery.
    properties (Access = private)
        StackReference
        Name
        Identifier
    end
    methods
        function obj = WriteContext(stack, name, identifier)
            obj.StackReference = matlab.lang.WeakReference(stack);
            obj.Name = name;
            obj.Identifier = identifier;
        end
        function status = begin(obj, count)
            status = [];
            stack = obj.StackReference.Handle;
            if isempty(stack) || ~isvalid(stack), return; end
            try
                status = stack.addStatus("Running",Identifier=obj.Identifier, ...
                    Message="Writing " + count + " result bytes to " + obj.Name);
            catch cause
                warning("statusMgr:Output:ProgressFailure","%s",cause.message);
            end
        end
        function finish(obj, status, failure)
            stack = obj.StackReference.Handle;
            if isempty(stack) || ~isvalid(stack), return; end
            try
                if ~isempty(status) && isvalid(status) && ~status.IsComplete
                    stack.removeStatus(status);
                end
                if ~isempty(failure)
                    current = stack.CurrentStatus;
                    if current.Type ~= statusMgr.StatusType.Error || ~isequal(current.Data,failure)
                        stack.addError(failure);
                    end
                end
            catch cause
                warning("statusMgr:Output:ProgressFailure","%s",cause.message);
            end
        end
    end
end
