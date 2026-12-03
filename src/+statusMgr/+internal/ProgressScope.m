classdef ProgressScope < handle
    %ProgressScope - Keep timing state for a stack's progress scope

    properties (Access = private)
        Stack
        Status = []
        Timer = []
        CompletionListener = []
        Started
        StageStarted
        Stage (1,1) string = ""
        Message (1,1) string = ""
        Value (1,1) double = NaN
        Reports (1,1) double = 0
        Records = table(strings(0,1),zeros(0,1),zeros(0,1), ...
            VariableNames=["Stage","Seconds","Reports"])
    end

    methods
        function obj = ProgressScope(stack)
            obj.Stack = stack;
            obj.Started = tic;
            statuses = stack.Statuses;
            index = find(ismember([statuses.Type], ...
                [statusMgr.StatusType.Running,statusMgr.StatusType.RunningCancellable]) ...
                & ~[statuses.IsComplete],1,"last");
            if ~isempty(index)
                obj.Status = statuses(index);
                obj.CompletionListener = addlistener(obj.Status,"Completed", ...
                    @(~,~) obj.stopTimer());
                obj.Timer = timer(ExecutionMode="fixedSpacing",Period=0.5, ...
                    Name="Status Manager progress",TimerFcn=@(~,~) obj.publish());
                start(obj.Timer);
            end
        end

        function stage(obj,message)
            obj.recordStage();
            obj.Stage = extractBefore(message + newline,newline);
            obj.StageStarted = tic;
            obj.Reports = 0;
        end

        function message = report(obj,message,value)
            obj.Message = message;
            obj.Value = value;
            obj.Reports = obj.Reports + 1;
            message = obj.elapsedMessage();
        end

        function records = finish(obj)
            obj.stopTimer();
            obj.recordStage();
            obj.Stage = "";
            records = obj.Records;
        end

        function delete(obj)
            obj.stopTimer();
            if ~isempty(obj.CompletionListener)
                delete(obj.CompletionListener);
            end
            obj.CompletionListener = [];
        end
    end

    methods (Access = private)
        function message = elapsedMessage(obj)
            message = obj.Message + newline + ...
                string(sprintf("Elapsed: %.0f s",toc(obj.Started)));
        end

        function publish(obj)
            % Timer callbacks can run only when MATLAB yields.
            if ~isvalid(obj.Stack) || isempty(obj.Status) ...
                    || ~isvalid(obj.Status) || obj.Status.IsComplete
                obj.stopTimer();
                return
            end
            if obj.Message ~= ""
                obj.Stack.updateStatus(obj.Status, ...
                    Message=obj.elapsedMessage(),Value=obj.Value);
            end
        end

        function recordStage(obj)
            if obj.Stage ~= ""
                obj.Records(end+1,:) = {obj.Stage,toc(obj.StageStarted),obj.Reports};
            end
        end

        function stopTimer(obj)
            if ~isempty(obj.Timer) && isvalid(obj.Timer)
                stop(obj.Timer);
                delete(obj.Timer);
            end
            obj.Timer = [];
        end
    end
end
