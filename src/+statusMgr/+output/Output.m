classdef (Abstract) Output < handle & matlab.mixin.Heterogeneous
    %OUTPUT Common lifecycle for named status observers and data writers.
    % Close finishes an output normally. Abort releases it without committing
    % pending data. A manager closes owned outputs and detaches borrowed ones.
    properties (SetAccess = protected)
        LastError = []
    end
    properties (Access = private)
        Owner = []
    end
    methods (Abstract)
        close(obj)
    end
    methods
        function abort(obj)
            %ABORT Release resources without committing pending data.
            obj.close();
        end
        function tf = isBusy(~)
            %ISBUSY Whether an operation currently prevents finalization.
            tf = false;
        end
    end
    methods (Hidden)
        function registerOwner(obj, owner)
            if ~isempty(obj.Owner) && ~isempty(obj.Owner.Handle) && isvalid(obj.Owner.Handle)
                error("statusMgr:Output:Registered","Remove the output before registering it again.");
            end
            obj.Owner = matlab.lang.WeakReference(owner);
        end
        function releaseOwner(obj, owner)
            if ~isempty(obj.Owner) && isequal(obj.Owner.Handle,owner)
                obj.Owner = [];
            end
        end
    end
    methods (Access = protected)
        function changed = rememberFailure(obj, cause)
            changed = isempty(obj.LastError) || ~strcmp(obj.LastError.identifier,cause.identifier) ...
                || ~strcmp(obj.LastError.message,cause.message);
            obj.LastError = cause;
        end
    end
    methods (Static, Sealed, Access = protected)
        function obj = getDefaultScalarElement() %#ok<STOUT>
            error("statusMgr:output:noDefault","Output has no default scalar element.");
        end
    end
end
