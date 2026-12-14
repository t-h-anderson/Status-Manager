classdef FailingObserver < statusMgr.view.RecordingView
    methods
        function obj = FailingObserver(stack)
            obj@statusMgr.view.RecordingView(stack);
        end
    end
    methods (Access = protected)
        function displayStatus(~, ~, ~)
            error("test:Output:Observer","Injected observer failure.");
        end
    end
end
