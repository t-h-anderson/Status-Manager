classdef tTimings < matlab.unittest.TestCase
    methods (Test)
        function emptyQueryReturnsTypedTableAndZero(testCase)
            stack = makeStack(testCase);
            rows = stack.timings();
            testCase.verifySize(rows,[0 5]);
            testCase.verifyEqual(rows.Properties.VariableNames, ...
                {'ID','Identifier','Type','Seconds','IsComplete'});
            testCase.verifyClass(rows.Type,'statusMgr.StatusType');
            testCase.verifyEqual(stack.timeSpent(Identifier="Missing"),0);
        end

        function repeatedIdentifiersAreGroupedAcrossTypes(testCase)
            stack = makeStack(testCase);
            first = stack.addStatus("Running",Identifier="Phase1");
            first.complete();
            second = stack.addStatus("RunningCancellable",Identifier="Phase1");
            second.complete();
            other = stack.addStatus("Running",Identifier="Other");
            other.complete();
            rows = stack.timings(Identifier="Phase1");
            testCase.verifySize(rows,[2 5]);
            testCase.verifyNotEqual(rows.ID(1),rows.ID(2));
            testCase.verifyEqual(stack.timeSpent(Identifier="Phase1"), ...
                sum(rows.Seconds),AbsTol=0);
            testCase.verifySize(stack.timings(Identifier="Phase1",Type="RunningCancellable"),[1 5]);
        end

        function identifierQueriesAreExactAndAcceptVectors(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running",Identifier="Phase1").complete();
            stack.addStatus("Running",Identifier="Phase10").complete();
            testCase.verifySize(stack.timings(Identifier="Phase1"),[1 5]);
            testCase.verifySize(stack.timings(Identifier=["Phase1","Phase10"]),[2 5]);
            testCase.verifyEmpty(stack.timings(Identifier="Phase*"));
        end

        function onlyRunningTypesAreRecorded(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Info",Identifier="Phase1").complete();
            stack.addStatus("Warning",Identifier="Phase1").complete();
            stack.addStatus("Error",Identifier="Phase1").complete();
            testCase.verifyEmpty(stack.timings());
            testCase.verifyEmpty(stack.timings(Type="Warning"));
        end

        function activeQueriesAdvanceWithoutTimer(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager elapsed");
            stack.addStatus("Running",Identifier="Phase1");
            first = stack.timeSpent(Identifier="Phase1");
            pause(0.02);
            testCase.verifyGreaterThan(stack.timeSpent(Identifier="Phase1"),first);
            testCase.verifyFalse(stack.timings().IsComplete);
            testCase.verifyEqual(timerfindall(Name="Status Manager elapsed"),previousTimers);
        end

        function completionFreezesDurationAndRemovalDoesNotDuplicate(testCase)
            stack = makeStack(testCase);
            status = stack.addStatus("Running",Identifier="Phase1");
            status.complete();
            before = stack.timings();
            pause(0.02);
            status.complete();
            stack.removeStatus(status);
            testCase.verifyEqual(stack.timings(),before);
            testCase.verifyTrue(before.IsComplete);
        end

        function nestedLifetimesIncludeChildTime(testCase)
            stack = makeStack(testCase);
            parent = stack.addStatus("Running",Identifier="Parent");
            child = stack.addStatus("Running",Identifier="Child");
            pause(0.02);
            child.complete();
            parent.complete();
            testCase.verifyGreaterThanOrEqual(stack.timeSpent(Identifier="Parent"), ...
                stack.timeSpent(Identifier="Child"));
            testCase.verifyEqual(stack.timeSpent(),sum(stack.timings().Seconds),AbsTol=0);
        end

        function separateStacksKeepIndependentHistories(testCase)
            outer = makeStack(testCase);
            inner = makeStack(testCase);
            outer.addStatus("Running",Identifier="Outer").complete();
            inner.addStatus("Running",Identifier="Inner").complete();
            testCase.verifyEqual(outer.timings().Identifier,"Outer");
            testCase.verifyEqual(inner.timings().Identifier,"Inner");
        end

        function sharedStatusFinishesOnEachOwningStack(testCase)
            first = makeStack(testCase);
            second = makeStack(testCase);
            status = statusMgr.Status("Running",Identifier="Shared");
            first.add(status);
            pause(0.02);
            second.add(status);
            status.complete();
            testCase.verifyTrue(first.timings().IsComplete);
            testCase.verifyTrue(second.timings().IsComplete);
            testCase.verifyGreaterThan(first.timeSpent(),second.timeSpent());
        end

        function duplicateAttachmentIsTimedOnce(testCase)
            stack = makeStack(testCase);
            status = stack.addStatus("Running",Identifier="Shared");
            stack.add(status);
            stack.removeStatus(status);
            testCase.verifySize(stack.timings(),[1 5]);
        end

        function completedStatusDoesNotStartAnotherLifetime(testCase)
            stack = makeStack(testCase);
            status = statusMgr.Status("Running",Identifier="Done");
            status.complete();
            stack.add(status);
            testCase.verifyEmpty(stack.timings());
        end

        function clearingHistoryKeepsActiveClock(testCase)
            stack = makeStack(testCase);
            stack.addStatus("Running",Identifier="Done").complete();
            stack.addStatus("Running",Identifier="Active");
            before = stack.timeSpent(Identifier="Active");
            stack.clearTimings();
            testCase.verifyEqual(stack.timings().Identifier,"Active");
            testCase.verifyGreaterThanOrEqual(stack.timeSpent(),before);
        end

        function suppressionDoesNotRemoveTiming(testCase)
            stack = makeStack(testCase);
            stack.suppressIdentifier("Phase1");
            status = stack.addStatus("Running",Identifier="Phase1");
            testCase.verifyFalse(status.IsVisible);
            status.complete();
            testCase.verifySize(stack.timings(Identifier="Phase1"),[1 5]);
        end

        function identifiersToggleOneTimerForTheStack(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager elapsed");
            first = stack.addStatus("Running",Identifier="Phase1");
            second = stack.addStatus("Running",Identifier="Phase2");
            stack.ElapsedIdentifiers = "Phase*";
            testCase.verifyNumElements(timerfindall(Name="Status Manager elapsed"), ...
                numel(previousTimers)+1);
            first.complete();
            testCase.verifyNumElements(timerfindall(Name="Status Manager elapsed"), ...
                numel(previousTimers)+1);
            second.complete();
            testCase.verifyEqual(timerfindall(Name="Status Manager elapsed"),previousTimers);
        end

        function disablingDisplayReleasesTimerWithoutEndingTiming(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager elapsed");
            stack.ElapsedIdentifiers = "Phase1";
            stack.addStatus("Running",Identifier="Phase1");
            stack.ElapsedIdentifiers = string.empty(1,0);
            testCase.verifyEqual(timerfindall(Name="Status Manager elapsed"),previousTimers);
            testCase.verifyFalse(stack.timings().IsComplete);
        end

        function stackDeletionReleasesTimerAndStatusRemainsUsable(testCase)
            stack = makeStack(testCase);
            previousTimers = timerfindall(Name="Status Manager elapsed");
            stack.ElapsedIdentifiers = "Phase1";
            status = stack.addStatus("Running",Identifier="Phase1");
            delete(stack);
            testCase.verifyEqual(timerfindall(Name="Status Manager elapsed"),previousTimers);
            testCase.verifyWarningFree(@() status.complete());
        end

        function durationFinishesBeforeCompletionCallback(testCase)
            stack = makeStack(testCase);
            status = stack.addStatus("Running",Identifier="Phase1", ...
                CompletionFcn=@(~) verifyFrozen(testCase,stack));
            status.complete();
        end

        function throwingCompletionCallbackStillFinalizesTiming(testCase)
            stack = makeStack(testCase);
            status = stack.addStatus("Running",Identifier="Phase1", ...
                CompletionFcn=@(~) error("test:completion","Expected failure"));
            testCase.verifyError(@() status.complete(),"test:completion");
            testCase.verifyTrue(stack.timings().IsComplete);
            testCase.verifyEqual(stack.CurrentStatus.Type,statusMgr.StatusType.Idle);
        end

        function cancellingParentStopsActiveChildScope(testCase)
            stack = makeStack(testCase);
            testCase.verifyError(@() stack.runCancellable( ...
                @(parent) cancelParent(stack,parent),CatchErrors=false),"statusMgr:cancelled");
            testCase.verifyTrue(all(stack.timings().IsComplete));
        end

        function errorUnwindsStatusLifetime(testCase)
            stack = makeStack(testCase);
            testCase.verifyError(@() stack.run(@() error("test:work","Expected failure"), ...
                Identifier="Phase1",CatchErrors=false),"test:work");
            testCase.verifyTrue(stack.timings(Identifier="Phase1").IsComplete);
        end
    end
end

function stack = makeStack(testCase)
stack = statusMgr.Stack();
testCase.addTeardown(@() delete(stack));
end

function verifyFrozen(testCase,stack)
before = stack.timings();
testCase.verifyTrue(before.IsComplete);
pause(0.02);
testCase.verifyEqual(stack.timings(),before);
end

function cancelParent(stack,parent)
[child,childCleanup] = stack.addStatus("RunningCancellable",Identifier="Child"); %#ok<NASGU>
scope = stack.withCancellation(child); %#ok<NASGU>
parent.complete();
stack.checkpoint();
end
