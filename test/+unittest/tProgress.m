classdef tProgress < matlab.unittest.TestCase
    methods (TestMethodSetup)
        function isolateRegistry(testCase)
            token = statusMgr.util.StatusManager.snapshot();
            testCase.addTeardown(@() statusMgr.util.StatusManager.restore(token));
            statusMgr.util.StatusManager.clear();
        end
    end

    methods (Test)
        function summaryStartsEmpty(testCase)
            stack = makeStack(testCase);
            records = stack.progressSummary();
            testCase.verifySize(records,[0 3]);
            testCase.verifyEqual(records.Properties.VariableNames, ...
                {'Stage','Seconds','Reports'});
        end

        function recordsStagesCountsAndElapsed(testCase)
            stack = makeStack(testCase);
            recorder = statusMgr.view.RecordingView(stack);
            testCase.addTeardown(@() delete(recorder));
            stack.runCancellable(@(~) reportStages(),CatchErrors=false);
            records = stack.progressSummary();
            testCase.verifyEqual(records.Stage,["Controllers";"Dependencies"]);
            testCase.verifyEqual(records.Reports,[3;2]);
            testCase.verifyGreaterThanOrEqual(records.Seconds,zeros(2,1));
            testCase.verifyTrue(any(contains(recorder.RecordedStatuses.Message,"Elapsed:")));
        end

        function nestedScopeSharesOneTimer(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running");
            outer = stack.beginProgress();
            testCase.addTeardown(@() delete(outer));
            previousTimers = timerfindall(Name="Status Manager progress");
            nested = stack.beginProgress();
            stack.stage("Shared",0);
            delete(nested);
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            testCase.verifyEmpty(stack.progressSummary());
            delete(outer);
            testCase.verifyEqual(stack.progressSummary().Stage,"Shared");
        end

        function separateStacksKeepSeparateRecords(testCase)
            outer = makeStack(testCase);
            inner = makeStack(testCase);
            outer.runCancellable(@(~) nestedStacks(inner),CatchErrors=false);
            testCase.verifyEqual(outer.progressSummary().Stage,["Outer before";"Outer after"]);
            testCase.verifyEqual(inner.progressSummary().Stage,"Inner");
        end

        function summaryConvenienceUsesCurrentRoute(testCase)
            stack = makeStack(testCase);
            stack.runCancellable(@(~) reportStages(),CatchErrors=false);
            route = statusMgr.util.StatusManager.withStack(stack);
            testCase.addTeardown(@() delete(route));
            testCase.verifyEqual(statusMgr.util.StatusManager.progressSummary(), ...
                stack.progressSummary());
        end

        function scopeWithoutRunningStatusRecordsWithoutTimer(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager progress");
            cleanup = stack.beginProgress();
            testCase.addTeardown(@() delete(cleanup));
            stack.stage("Offline",0);
            stack.report("Done",1);
            delete(cleanup);
            testCase.verifyEqual(stack.progressSummary().Stage,"Offline");
            testCase.verifyEqual(stack.progressSummary().Reports,2);
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            testCase.verifyEqual(stack.CurrentStatus.Type,statusMgr.StatusType.Idle);
        end

        function ordinaryReportingDoesNotEnableTiming(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running");
            previousTimers = timerfindall(Name="Status Manager progress");
            stack.report("Plain progress",0.5);
            testCase.verifyEqual(stack.CurrentStatus.Message,"Plain progress");
            testCase.verifyEqual(stack.CurrentStatus.Value,0.5);
            testCase.verifyEmpty(stack.progressSummary());
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
        end

        function timerRefreshesElapsedMessage(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running");
            cleanup = stack.beginProgress();
            testCase.addTeardown(@() delete(cleanup));
            stack.stage("Waiting",0.25);
            initialMessage = stack.CurrentStatus.Message;
            pause(1.2);
            drawnow;
            testCase.verifyNotEqual(stack.CurrentStatus.Message,initialMessage);
            testCase.verifyEqual(stack.CurrentStatus.Value,0.25);
        end

        function newStageBypassesReportThrottle(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running");
            cleanup = stack.beginProgress();
            testCase.addTeardown(@() delete(cleanup));
            stack.report("Previous work",0.25);
            stack.stage("New stage",0.5);
            testCase.verifyTrue(startsWith(stack.CurrentStatus.Message,"New stage"));
            testCase.verifyEqual(stack.CurrentStatus.Value,0.5);
        end

        function errorReleasesTimerAndSavesStage(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager progress");
            testCase.verifyError(@() stack.runCancellable(@(~) failWork(), ...
                CatchErrors=false),"test:progressFailure");
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            testCase.verifyEqual(stack.progressSummary().Stage,"Failing");
        end

        function cancellationReleasesTimer(testCase)
            stack = makeStack(testCase);
            listener = addlistener(stack,"StatusUpdated",@(~,~) cancelDependencies(stack));
            testCase.addTeardown(@() delete(listener));
            previousTimers = timerfindall(Name="Status Manager progress");
            testCase.verifyError(@() stack.runCancellable(@(~) reportStages(), ...
                CatchErrors=false),"statusMgr:cancelled");
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            testCase.verifyEqual(stack.CurrentStatus.Type,statusMgr.StatusType.Idle);
        end

        function completionStopsTimerBeforeScopeCleanup(testCase)
            stack = makeStack(testCase);
            status = stack.addStatus("Running");
            previousTimers = timerfindall(Name="Status Manager progress");
            cleanup = stack.beginProgress();
            testCase.addTeardown(@() delete(cleanup));
            stack.stage("Complete",1);
            status.complete();
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            delete(cleanup);
            testCase.verifyEqual(stack.progressSummary().Stage,"Complete");
        end

        function stackDeletionReleasesTimerAndCleanupRemainsSafe(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running");
            previousTimers = timerfindall(Name="Status Manager progress");
            cleanup = stack.beginProgress();
            testCase.addTeardown(@() delete(cleanup));
            stack.stage("Closing");
            delete(stack);
            testCase.verifyEqual(timerfindall(Name="Status Manager progress"),previousTimers);
            testCase.verifyWarningFree(@() delete(cleanup));
        end

        function newScopeReplacesLastSummary(testCase)
            stack = makeStack(testCase);
            first = stack.beginProgress();
            stack.stage("First");
            delete(first);
            second = stack.beginProgress();
            testCase.addTeardown(@() delete(second));
            stack.stage("Second");
            testCase.verifyEqual(stack.progressSummary().Stage,"First");
            delete(second);
            testCase.verifyEqual(stack.progressSummary().Stage,"Second");
        end
    end
end

function stack = makeStack(testCase)
stack = statusMgr.Stack();
testCase.addTeardown(@() delete(stack));
end

function reportStages()
cleanup = statusMgr.util.StatusManager.beginProgress(); %#ok<NASGU>
statusMgr.util.StatusManager.stage("Controllers" + newline + "Details",0);
statusMgr.util.StatusManager.report("Checking controller 1 of 2",0.5);
statusMgr.util.StatusManager.report("Checked 2 controllers",1);
statusMgr.util.StatusManager.stage("Dependencies");
statusMgr.util.StatusManager.report("Scanning dependency tree");
end

function nestedStacks(inner)
cleanup = statusMgr.util.StatusManager.beginProgress(); %#ok<NASGU>
statusMgr.util.StatusManager.stage("Outer before");
inner.runCancellable(@(~) innerWork(),CatchErrors=false);
statusMgr.util.StatusManager.stage("Outer after");
end

function innerWork()
cleanup = statusMgr.util.StatusManager.beginProgress(); %#ok<NASGU>
statusMgr.util.StatusManager.stage("Inner");
end

function failWork()
cleanup = statusMgr.util.StatusManager.beginProgress(); %#ok<NASGU>
statusMgr.util.StatusManager.stage("Failing");
error("test:progressFailure","Expected test failure.");
end

function cancelDependencies(stack)
status = stack.CurrentStatus;
if contains(status.Message,"Dependencies")
    status.complete();
end
end
