classdef tCancellation < matlab.unittest.TestCase
    methods (Test)
        function completionThrowsKnownError(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            testCase.verifyError(@() stack.runCancellable(@cancelAndCheck, ...
                CatchErrors=false),"statusMgr:cancelled");
        end
        function callbackBoundaryReportsPlainCancellation(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            recorder = statusMgr.view.RecordingView(stack);
            testCase.addTeardown(@() delete(recorder));
            stack.invoke(@() stack.runCancellable(@cancelAndCheck,CatchErrors=false));
            testCase.verifyEqual(stack.CurrentStatus.Identifier,"statusMgr:cancelled");
            testCase.verifyEqual(stack.CurrentStatus.Message,"Operation was cancelled.");
            testCase.verifyFalse(any(contains(recorder.RecordedStatuses.Message,"Error in")));
        end
        function nestedStackRestoresOuterCancellation(testCase)
            outer = statusMgr.Stack();
            inner = statusMgr.Stack();
            testCase.addTeardown(@() delete(outer));
            testCase.addTeardown(@() delete(inner));
            testCase.verifyError(@() outer.runCancellable( ...
                @(status) nestedWork(status,inner),CatchErrors=false),"statusMgr:cancelled");
        end
        function completedStatusStillCancelsBoundScope(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            status = stack.addStatus("RunningCancellable");
            scope = stack.withCancellation(status);
            testCase.addTeardown(@() delete(scope));
            status.complete();
            testCase.verifyError(@statusMgr.util.StatusManager.checkpoint,"statusMgr:cancelled");
        end
        function normalProgressReturnsResult(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            result = stack.runCancellable(@normalWork,CatchErrors=false);
            testCase.verifyEqual(result,42);
        end
    end
end
function cancelAndCheck(status)
status.complete();
statusMgr.util.StatusManager.checkpoint();
end
function nestedWork(status,inner)
inner.runCancellable(@normalWork,CatchErrors=false);
status.complete();
statusMgr.util.StatusManager.checkpoint();
end
function result = normalWork(~)
statusMgr.util.StatusManager.report("Working",0);
statusMgr.util.StatusManager.checkpoint();
result = 42;
end
