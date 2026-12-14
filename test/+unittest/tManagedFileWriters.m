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
            token = statusMgr.util.StatusManager.snapshot();
            testCase.addTeardown(@() statusMgr.util.StatusManager.restore(token));
            testCase.addTeardown(@() statusMgr.util.StatusManager.clear("ManagedWriterTest"));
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
            before = StatusManager.writerStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(count,3);
            testCase.verifyEqual(before.PendingBytes,3);
            testCase.verifyEmpty(testCase.Stack.timings());
            after = StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'abc');
            testCase.verifyEqual(after.WriteCount,1);
            testCase.verifyEqual(after.PendingBytes,0);
            testCase.verifyFalse(after.IsOpen);
            testCase.verifyError(@() StatusManager.writeData("ManagedWriterTest","Results","x"), ...
                "statusMgr:StatusManagerGroup:unknownWriter");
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
            StatusManager.closeWriter("ManagedWriterTest","Results");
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
            StatusManager.flushWriter("ManagedWriterTest","First");
            warningStatus = testCase.Stack.addStatus("Warning",Message="Unrelated",Data=uint8('ignored'));
            testCase.Stack.removeStatus(warningStatus);
            testCase.Stack.ElapsedIdentifiers = "output:*";
            StatusManager.writeData("ManagedWriterTest","First","a2");
            StatusManager.writeData("ManagedWriterTest","Second","b2");
            StatusManager.closeWriter("ManagedWriterTest","First");
            StatusManager.closeWriter("ManagedWriterTest","Second");
            testCase.verifyEqual(fileread(testCase.Filename),'a1a2');
            testCase.verifyEqual(fileread(testCase.Filename+".other"),'b1b2');
        end

        function tSuppressionDoesNotDiscardOutput(testCase)
            import statusMgr.util.StatusManager
            testCase.Stack.suppressIdentifier("output:*");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end

        function tCheckpointFlushesAfterInterval(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename,FlushInterval=0.2);
            StatusManager.writeData("ManagedWriterTest","Results","checkpoint");
            before = StatusManager.writerStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(before.WriteCount,0);
            pause(0.25);
            StatusManager.checkpointWriter("ManagedWriterTest","Results");
            after = StatusManager.writerStatistics("ManagedWriterTest","Results");
            testCase.verifyEqual(after.WriteCount,1);
            testCase.verifyEqual(after.PendingBytes,0);
            StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'checkpoint');
        end

        function tAppendAndFormattedUnicodeText(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Initial",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Initial",sprintf('first\n'));
            StatusManager.closeWriter("ManagedWriterTest","Initial");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,Mode="a");
            text = sprintf('%s %.2f\n',char(945),1.25);
            StatusManager.writeData("ManagedWriterTest","Results",text);
            StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first\n%s',text));
        end

        function tDuplicateNamePreservesFileAndPendingRecords(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename),"statusMgr:StatusManagerGroup:duplicateWriter");
            StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end

        function tInvalidDestinationReportsAndRethrows(testCase)
            import statusMgr.util.StatusManager
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","Results", ...
                Filename=testCase.Filename+"/missing.txt"),"statusMgr:BufferedOutputWriter:Open");
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyError(@() StatusManager.writerStatistics("ManagedWriterTest","Results"), ...
                "statusMgr:StatusManagerGroup:unknownWriter");
        end

        function tFileFailureReportsAndRethrowsDirectly(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            writer.open();
            group.addWriter("Results",writer);
            StatusManager.writeData("ManagedWriterTest","Results","pending");
            testCase.verifyError(@() StatusManager.flushWriter("ManagedWriterTest","Results"), ...
                "test:BufferedOutputWriter:DiskFailure");
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Data.identifier,'test:BufferedOutputWriter:DiskFailure');
            timings = testCase.Stack.timings(Identifier="output:write");
            testCase.verifyTrue(all(timings.IsComplete));
            testCase.verifyError(@() StatusManager.closeWriter("ManagedWriterTest","Results"), ...
                "test:BufferedOutputWriter:DiskFailure");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(numEntries(group.Writers),0);
        end

        function tClearReleasesWritersEvenWithRetainedGroup(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            writer = group.Writers{"Results"};
            StatusManager.writeData("ManagedWriterTest","Results","discard");
            StatusManager.clear("ManagedWriterTest");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(numEntries(group.Writers),0);
            testCase.verifyTrue(isvalid(testCase.Stack));
            testCase.verifyEqual(fileread(testCase.Filename),'');
            replacement = StatusManager.make("ManagedWriterTest");
            testCase.addTeardown(@() delete(replacement));
        end

        function tDeletedStackDoesNotPreventFinalFileWrite(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("ManagedWriterTest","Results","kept");
            delete(testCase.Stack);
            StatusManager.closeWriter("ManagedWriterTest","Results");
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
            StatusManager.closeWriter("ManagedWriterTest","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'partial report');
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Idle);
        end

        function tCloseFailureReportsAndReleasesWriter(testCase)
            import statusMgr.util.StatusManager
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = unittest.helpers.FailingCloseWriter(testCase.Filename);
            writer.open();
            group.addWriter("Results",writer);
            StatusManager.writeData("ManagedWriterTest","Results","written");
            testCase.verifyError(@() StatusManager.closeWriter("ManagedWriterTest","Results"), ...
                "test:BufferedOutputWriter:CloseFailure");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(numEntries(group.Writers),0);
            testCase.verifyEqual(testCase.Stack.CurrentStatus.Type,statusMgr.StatusType.Error);
            testCase.verifyEqual(fileread(testCase.Filename),'written');
        end

        function tGroupDeletionReleasesOwnedWriter(testCase)
            group = statusMgr.util.StatusManagerGroup;
            stack = group.Stack;
            testCase.addTeardown(@() delete(stack));
            group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            writer = group.Writers{"Results"};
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
            testCase.verifyError(@() StatusManager.flushWriter("ManagedWriterTest","Missing"), ...
                "statusMgr:StatusManagerGroup:unknownWriter");
            testCase.verifyError(@() StatusManager.closeWriter("ManagedWriterTest","Missing"), ...
                "statusMgr:StatusManagerGroup:unknownWriter");
            testCase.verifyError(@() StatusManager.addFileWriter("ManagedWriterTest","",Filename=testCase.Filename), ...
                "statusMgr:StatusManagerGroup:emptyWriterName");
            testCase.verifyFalse(isfile(testCase.Filename));
        end

        function tWriterNameCanBeReusedAfterClose(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename);
            StatusManager.writeData("ManagedWriterTest","Results","first");
            StatusManager.closeWriter("ManagedWriterTest","Results");
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,Mode="a");
            StatusManager.writeData("ManagedWriterTest","Results","second");
            StatusManager.closeWriter("ManagedWriterTest","Results");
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
            writer = group.Writers{"Results"};
            testCase.verifyError(@() group.addWriter("Again",writer), ...
                "statusMgr:StatusManagerGroup:registeredWriter");
            testCase.verifyError(@() other.addWriter("Borrowed",writer), ...
                "statusMgr:StatusManagerGroup:managedWriter");
        end

        function tShutdownReleasesWritersBeforeStacks(testCase)
            import statusMgr.util.StatusManager
            StatusManager.addFileWriter("ManagedWriterTest","Results",Filename=testCase.Filename,FlushInterval=60);
            group = StatusManager.get("ManagedWriterTest",Type="StatusManagerGroup");
            writer = group.Writers{"Results"};
            StatusManager.writeData("ManagedWriterTest","Results","discard");
            StatusManager.shutdown();
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyFalse(isvalid(testCase.Stack));
            testCase.verifyEqual(fileread(testCase.Filename),'');
            replacement = StatusManager.make("ManagedWriterTest");
            testCase.addTeardown(@() delete(replacement));
        end
    end
end
