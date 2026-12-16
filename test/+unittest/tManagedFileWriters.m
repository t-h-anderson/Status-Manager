classdef tManagedFileWriters < matlab.unittest.TestCase
    % Exercise the manager API and group ownership of result writers.
    properties
        Filename
        Stack
    end
    methods (TestMethodSetup)
        function setup(testCase)
            fixture = testCase.applyFixture(matlab.unittest.fixtures.WorkingFolderFixture);
            testCase.Filename = string(fullfile(fixture.Folder,"results.txt"));
            isolation = statusMgr.util.StatusManager.isolate();
            testCase.addTeardown(@() delete(isolation));
            testCase.Stack = statusMgr.util.StatusManager.make("ManagedWriterTest");
            testCase.addTeardown(@() delete(testCase.Stack));
        end
    end
    methods (Test)
        function tManagerOwnsWriterAndFlushesOnClose(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename,FlushInterval=60);
            count = StatusManager.writeData("ManagedWriterTest","Results","abc");
            before = StatusManager.outputStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(count,3);
            testCase.verifyEqual(before.PendingBytes,3);
            testCase.verifyEmpty(testCase.Stack.timings());
            after = StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'abc');
            testCase.verifyEqual(after.WriteCount,1);
            testCase.verifyEqual(after.PendingBytes,0);
            testCase.verifyFalse(after.IsOpen);
            testCase.verifyError(@() StatusManager.writeData("ManagedWriterTest","Results","x"), ...
                "statusMgr:StatusManagerGroup:UnknownOutput");
        end

        function tStatusTracksActualBatchWrites(testCase)
            import statusMgr.util.StatusManager
            view = statusMgr.view.RecordingView(testCase.Stack);
            testCase.addTeardown(@() delete(view));
            progress = testCase.Stack.addStatus("Running",Message="Calculation running");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename, ...
                BufferLimit=4,FlushInterval=60,Identifier="results:write");
            StatusManager.writeData("ManagedWriterTest","Results","ab");
            StatusManager.writeData("ManagedWriterTest","Results","cd");
            StatusManager.writeData("ManagedWriterTest","Results","ef");
            StatusManager.closeOutput("ManagedWriterTest","Results");
            records = testCase.Stack.timings(Identifier="results:write");
            testCase.verifyEqual(height(records),2);
            testCase.verifyTrue(all(records.IsComplete));
            testCase.verifyEqual(testCase.Stack.CurrentStatus,progress);
            testCase.verifyFalse(progress.IsComplete);
            written = view.RecordedStatuses(view.RecordedStatuses.Identifier == "results:write",:);
            testCase.verifyEqual(height(written),2);
            testCase.verifyEmpty(written.Data{1});
            testCase.verifyEmpty(written.Data{2});
            testCase.verifyEqual(fileread(testCase.Filename),'abcdef');
        end

        function tTwoWritersAndOrdinaryStatusesStaySeparate(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","First",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.addFileWriter("ManagedWriterTest","Second",Filename=testCase.Filename+".other",FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","First","a1");
            StatusManager.writeData("ManagedWriterTest","Second","b1");
            StatusManager.flushOutput("ManagedWriterTest","First");
            warningStatus = testCase.Stack.addStatus("Warning",Message="Unrelated",Data=uint8('ignored'));
            testCase.Stack.removeStatus(warningStatus);
            testCase.Stack.ElapsedIdentifiers = "output:*";
            StatusManager.writeData("ManagedWriterTest","First","a2");
            StatusManager.writeData("ManagedWriterTest","Second","b2");
            StatusManager.closeOutput("ManagedWriterTest","First");
            StatusManager.closeOutput("ManagedWriterTest","Second");
            testCase.verifyEqual(fileread(testCase.Filename),'a1a2');
            testCase.verifyEqual(fileread(testCase.Filename+".other"),'b1b2');
        end

        function tSuppressionDoesNotDiscardOutput(testCase)
            import statusMgr.util.StatusManager
            testCase.Stack.suppressIdentifier("output:*");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end

        function tCheckpointFlushesAfterInterval(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename,FlushInterval=0.2);
            StatusManager.writeData("ManagedWriterTest","Results","checkpoint");
            before = StatusManager.outputStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(before.WriteCount,0);
            pause(0.25);
            StatusManager.checkpointOutput("ManagedWriterTest","Results");
            after = StatusManager.outputStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(after.WriteCount,1);
            testCase.verifyEqual(after.PendingBytes,0);
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'checkpoint');
        end

        function tAppendAndFormattedUnicodeText(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Initial",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Initial",sprintf('first\n'));
            StatusManager.closeOutput("ManagedWriterTest","Initial");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,Mode="a");
            text = sprintf('%s %.2f\n',char(945),1.25);
            StatusManager.writeData("ManagedWriterTest","Results",text);
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first\n%s',text));
        end

        function tDuplicateNamePreservesFileAndPendingRecords(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename),"statusMgr:StatusManagerGroup:DuplicateOutput");
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end

        function tInvalidDestinationReportsAndRethrows(testCase)
            import statusMgr.util.StatusManager
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename+"/missing.txt"),"statusMgr:FileWriter:Open");
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyError(@() StatusManager.outputStatistics("ManagedWriterTest","Results"), ...
                "statusMgr:StatusManagerGroup:UnknownOutput");
        end

        function tFileFailureReportsAndRethrowsDirectly(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            writer.open();
            group.addOutput("Results",writer,Owned=true);
            StatusManager.writeData("ManagedWriterTest","Results","pending");
            testCase.verifyError(@() StatusManager.flushOutput("ManagedWriterTest","Results"), ...
                "test:FileWriter:DiskFailure");
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Data.identifier,'test:FileWriter:DiskFailure');
            timings = testCase.Stack.timings(Identifier="output:write");
            testCase.verifyTrue(all(timings.IsComplete));
            testCase.verifyError(@() StatusManager.closeOutput("ManagedWriterTest","Results"), ...
                "test:FileWriter:DiskFailure");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(numel(group.outputNames()),0);
        end

        function tClearFlushesWritersEvenWithRetainedGroup(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            writer = group.getOutput("Results");
            StatusManager.writeData("ManagedWriterTest","Results","discard");
            StatusManager.clear("ManagedWriterTest");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyFalse(isvalid(group));
            testCase.verifyTrue(isvalid(testCase.Stack));
            testCase.verifyEqual(fileread(testCase.Filename),'discard');
            replacement = StatusManager.make("ManagedWriterTest");
            testCase.addTeardown(@() delete(replacement));
        end

        function tDeletedStackDoesNotPreventFinalFileWrite(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            delete(testCase.Stack);
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end

        function tCancelledCalculationStillAllowsFinalFlush(testCase)
            import statusMgr.util.StatusManager
            parent = testCase.Stack.addStatus("RunningCancellable",Message="Calculation running");
            cancellation = testCase.Stack.withCancellation(parent);
            testCase.addTeardown(@() delete(cancellation));
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","Results","partial report");
            parent.complete();
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'partial report');
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Idle);
        end

        function tCloseFailureReportsAndReleasesWriter(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = unittest.helpers.FailingCloseWriter(testCase.Filename);
            writer.open();
            group.addOutput("Results",writer,Owned=true);
            StatusManager.writeData("ManagedWriterTest","Results","written");
            testCase.verifyError(@() StatusManager.closeOutput("ManagedWriterTest","Results"), ...
                "test:FileWriter:CloseFailure");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(numel(group.outputNames()),0);
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyEqual(fileread(testCase.Filename),'written');
        end

        function tGroupDeletionReleasesOwnedWriter(testCase)
            group = statusMgr.util.StatusManagerGroup;
            stack = group.Stack;
            testCase.addTeardown(@() delete(stack));
            group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            writer = group.getOutput("Results");
            group.writeData("Results","discard");
            delete(group);
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyTrue(isvalid(stack));
            testCase.verifyEqual(fileread(testCase.Filename),'');
        end

        function tUnknownGroupAndWriterAreRejected(testCase)
            import statusMgr.util.StatusManager
            testCase.verifyError(@() StatusManager.writeData("MissingWriterTest","Results","x"), ...
                "statusMgr:StatusManager:unknownGroup");
            testCase.verifyError(@() StatusManager.flushOutput("ManagedWriterTest","Missing"), ...
                "statusMgr:StatusManagerGroup:UnknownOutput");
            testCase.verifyError(@() StatusManager.closeOutput("ManagedWriterTest","Missing"), ...
                "statusMgr:StatusManagerGroup:UnknownOutput");
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","",Filename=testCase.Filename), ...
                "statusMgr:StatusManagerGroup:EmptyOutputName");
            testCase.verifyFalse(isfile(testCase.Filename));
        end

        function tWriterNameCanBeReusedAfterClose(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Results","first");
            StatusManager.closeOutput("ManagedWriterTest","Results");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,Mode="a");
            StatusManager.writeData("ManagedWriterTest","Results","second");
            StatusManager.closeOutput("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'firstsecond');
        end

        function tGroupRejectsBorrowingAnAlreadyManagedWriter(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            other = statusMgr.util.StatusManagerGroup;
            otherStack = other.Stack;
            testCase.addTeardown(@() delete(otherStack));
            testCase.addTeardown(@() delete(other));
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename);
            writer = group.getOutput("Results");
            testCase.verifyError(@() group.addOutput("Again",writer), ...
                "statusMgr:Output:Registered");
            testCase.verifyError(@() other.addOutput("Borrowed",writer), ...
                "statusMgr:Output:Registered");
        end

        function tShutdownReleasesWritersBeforeStacks(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = group.getOutput("Results");
            StatusManager.writeData("ManagedWriterTest","Results","discard");
            StatusManager.shutdown();
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyFalse(isvalid(testCase.Stack));
            testCase.verifyEqual(fileread(testCase.Filename),'discard');
            replacement = StatusManager.make("ManagedWriterTest");
            testCase.addTeardown(@() delete(replacement));
        end
    end
end
