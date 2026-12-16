classdef ProbeOutput < statusMgr.output.Output
    properties
        Probe
        FailClose = false
        FailAbort = false
        Busy = false
    end
    methods
        function obj = ProbeOutput(probe)
            obj.Probe = probe;
        end
        function close(obj)
            obj.Probe.CloseCount = obj.Probe.CloseCount + 1;
            if obj.FailClose, error("test:Output:Close","Injected close failure."); end
        end
        function abort(obj)
            obj.Probe.AbortCount = obj.Probe.AbortCount + 1;
            if obj.FailAbort, error("test:Output:Abort","Injected abort failure."); end
        end
        function tf = isBusy(obj)
            tf = obj.Busy;
        end
    end
end
