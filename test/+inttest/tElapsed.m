classdef tElapsed < matlab.unittest.TestCase
    methods (Test)
        function displayUpdatesWithoutMutatingOrLoggingMessage(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            figure = uifigure(Visible="off");
            testCase.addTeardown(@() delete(figure));
            view = statusMgr.view.InputField(figure,stack);
            testCase.addTeardown(@() delete(view));
            recorder = statusMgr.view.RecordingView(stack);
            testCase.addTeardown(@() delete(recorder));
            stack.ElapsedIdentifiers = "Phase*";
            status = stack.addStatus("Running",Identifier="Phase1",Message="Working");
            initial = string(view.Field.Value);
            recorded = recorder.RecordedStatuses;
            pause(1.2);
            drawnow;
            testCase.verifySubstring(string(view.Field.Value),"Elapsed:");
            testCase.verifyNotEqual(string(view.Field.Value),initial);
            testCase.verifyEqual(status.Message,"Working");
            testCase.verifyEqual(recorder.RecordedStatuses,recorded);
            stack.updateStatus(status,Message="Next work");
            testCase.verifyTrue(startsWith(string(view.Field.Value),"Next work"));
            testCase.verifyEqual(status.Message,"Next work");
            stack.ElapsedIdentifiers = string.empty(1,0);
            testCase.verifyEqual(string(view.Field.Value),"Next work");
        end

        function unmatchedStatusUsesPlainDisplayButHasTiming(testCase)
            stack = statusMgr.Stack();
            testCase.addTeardown(@() delete(stack));
            figure = uifigure(Visible="off");
            testCase.addTeardown(@() delete(figure));
            view = statusMgr.view.InputField(figure,stack);
            testCase.addTeardown(@() delete(view));
            stack.ElapsedIdentifiers = "Phase1";
            stack.addStatus("Running",Identifier="Other",Message="Plain");
            testCase.verifyEqual(string(view.Field.Value),"Plain");
            testCase.verifyFalse(stack.timings(Identifier="Other").IsComplete);
        end
    end
end
