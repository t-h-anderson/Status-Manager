classdef ReentrantObserver < statusMgr.view.RecordingView
    properties
        Group
        Writer
        WriteErrors = string.empty(1,0)
        ReplacementErrors = string.empty(1,0)
        CloseErrors = string.empty(1,0)
        Reserved = false
    end
    methods
        function obj = ReentrantObserver(group, writer)
            obj@statusMgr.view.RecordingView(group.Stack);
            obj.Group = group;
            obj.Writer = writer;
        end
    end
    methods (Access = protected)
        function displayStatus(obj, status, ~)
            if status.Type ~= statusMgr.StatusType.Running, return; end
            obj.Reserved = obj.Group.hasOutput("Results");
            obj.Group.outputStatistics("Results");
            try
                obj.Writer.writeText("later");
            catch cause
                obj.WriteErrors(end+1) = string(cause.identifier);
            end
            try
                obj.Group.addFileWriter("Results",Filename=obj.Writer.Filename);
            catch cause
                obj.ReplacementErrors(end+1) = string(cause.identifier);
            end
            try
                obj.Group.closeOutput("Results");
            catch cause
                obj.CloseErrors(end+1) = string(cause.identifier);
            end
        end
    end
end
