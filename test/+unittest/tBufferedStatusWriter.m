classdef tBufferedStatusWriter < matlab.unittest.TestCase
    % Check complete records, shared stacks, flush timing and file lifetime.
    properties
        Filename
    end
    methods (TestMethodSetup)
        function setup(testCase)
            fixture = testCase.applyFixture(matlab.unittest.fixtures.WorkingFolderFixture);
            testCase.Filename = string(fullfile(fixture.Folder,"results.txt"));
        end
    end
    methods (Test)
        function tBatchesKeepEveryRecord(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,BufferLimit=8,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('abc'); writer.writeText('def');
            testCase.verifyEqual(writer.PublicationCount,0);
            testCase.verifyEqual(writer.PendingBytes,6);
            writer.writeText('ghij');
            testCase.verifyEqual(writer.PublicationCount,1);
            status = writer.Status;
            testCase.verifyFalse(status.IsVisible);
            writer.flush();
            testCase.verifyEqual(writer.Status,status);
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'abcdefghij');
            testCase.verifyEqual(writer.PublicationCount,2);
            testCase.verifyEqual(writer.WriteCount,2);
            testCase.verifyEqual(writer.Records,3);
            testCase.verifyEqual(writer.OpenCount,1);
            testCase.verifyEmpty(writer.Status);
        end
        function tEmptyOutputPublishesNothing(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText(''); writer.flush(); writer.close(); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'');
            testCase.verifyEqual(writer.PublicationCount,0);
            testCase.verifyEqual(writer.PendingBytes,0);
        end
        function tOversizedRecordDrainsEarlierText(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,BufferLimit=4,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('a'); writer.writeText('oversized'); writer.writeText('z'); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'aoversizedz');
            testCase.verifyLessThanOrEqual(writer.PeakBufferedBytes,4);
            testCase.verifyEqual(writer.PublicationCount,3);
        end
        function tUnicodeIsWrittenAsExactUtf8(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,BufferLimit=5);
            testCase.addTeardown(@() delete(writer));
            text = char([945 946 10 20013]);
            writer.open(); writer.writeText(text); writer.close();
            fileId = fopen(testCase.Filename,'rb');
            testCase.addTeardown(@() fclose(fileId));
            testCase.verifyEqual(fread(fileId,Inf,'*uint8')',unicode2native(text,'UTF-8'));
        end
        function tAppendKeepsTheFileOpen(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.fprintf('%s %.2f\n','first',1.25);
            writer.open("a"); writer.fprintf('second\n'); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first 1.25\nsecond\n'));
            testCase.verifyEqual(writer.OpenCount,1);
            writer.open("a"); writer.writeText('third'); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first 1.25\nsecond\nthird'));
        end
        function tTruncationDiscardsUnpublishedRecords(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('discard');
            writer.open("w"); writer.writeText('replacement'); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'replacement');
            testCase.verifyEqual(writer.PublicationCount,1);
            testCase.verifyEqual(writer.OpenCount,2);
        end
        function tCheckpointWritesWithoutASecondDelay(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,FlushInterval=0.2);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('checkpoint');
            testCase.verifyEqual(writer.PublicationCount,0);
            pause(0.25); writer.checkpoint();
            testCase.verifyEqual(writer.PublicationCount,1);
            testCase.verifyEqual(writer.PendingBytes,0);
            writer.close();
            testCase.verifyEqual(writer.PublicationCount,1);
            testCase.verifyEqual(fileread(testCase.Filename),'checkpoint');
        end
        function tSharedStackDoesNotMixTwoOutputFiles(testCase)
            stack = statusMgr.Stack;
            testCase.addTeardown(@() delete(stack));
            progress = stack.addStatus("Running",Message="Algorithm running");
            otherFilename = testCase.Filename+".other";
            first = statusMgr.util.BufferedStatusWriter(testCase.Filename,Stack=stack,FlushInterval=60);
            second = statusMgr.util.BufferedStatusWriter(otherFilename,Stack=stack,FlushInterval=60);
            testCase.addTeardown(@() delete(first)); testCase.addTeardown(@() delete(second));
            first.open(); second.open();
            first.writeText('a1'); first.flush(); second.writeText('b1'); second.flush();
            stack.updateStatus(progress,Message="Still running");
            first.writeText('a2'); first.flush(); second.writeText('b2'); second.flush();
            first.close(); second.close();
            testCase.verifyEqual(fileread(testCase.Filename),'a1a2');
            testCase.verifyEqual(fileread(otherFilename),'b1b2');
            testCase.verifyEqual(stack.CurrentStatus,progress);
            testCase.verifyFalse(progress.IsComplete);
            delete(first);
            testCase.verifyTrue(isvalid(stack));
        end
        function tSuppressionDoesNotDiscardResultBytes(testCase)
            stack = statusMgr.Stack;
            testCase.addTeardown(@() delete(stack));
            stack.suppressIdentifier("output:*");
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,Stack=stack,IsVisible=true);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('kept'); writer.flush();
            testCase.verifyFalse(writer.Status.IsVisible);
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tRefreshDoesNotRepeatAResultBatch(testCase)
            stack = statusMgr.Stack;
            testCase.addTeardown(@() delete(stack));
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,Stack=stack);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('kept'); writer.flush();
            extra = stack.addStatus("Warning",Message="Unrelated",Data=uint8('ignored'));
            stack.removeStatus(extra);
            stack.ElapsedIdentifiers = "output:*"; % Forces an elapsed-only refresh.
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
            testCase.verifyEqual(writer.WriteCount,1);
        end
        function tCompletedStatusIsReplacedForTheNextBatch(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('first'); writer.flush();
            previous = writer.Status;
            previous.complete();
            writer.writeText('second'); writer.flush();
            testCase.verifyNotEqual(writer.Status,previous);
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'firstsecond');
        end
        function tDetachedViewReportsAnErrorAndCanBeRebound(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('pending'); writer.View.setStack([]);
            testCase.verifyError(@() writer.flush(),"statusMgr:BufferedFileWriter:Disconnected");
            testCase.verifyEqual(writer.PendingBytes,7);
            writer.View.setStack(writer.Stack); writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'pending');
        end
        function tViewCannotObserveAnotherWritersStack(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename);
            other = statusMgr.Stack;
            testCase.addTeardown(@() delete(writer)); testCase.addTeardown(@() delete(other));
            testCase.verifyError(@() writer.View.setStack(other),"statusMgr:BufferedFileWriter:Stack");
        end
        function tFileFailureIsRethrownAndCloseReleasesResources(testCase)
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('pending');
            testCase.verifyError(@() writer.close(),"test:BufferedStatusWriter:DiskFailure");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,0);
            testCase.verifyEmpty(writer.Status);
            fileId = fopen(testCase.Filename,'wb');
            testCase.assertGreaterThanOrEqual(fileId,0); fclose(fileId);
        end
        function tClosedWriterAndInvalidDestination(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename+"/missing.txt");
            testCase.addTeardown(@() delete(writer));
            testCase.verifyError(@() writer.writeText('x'),"statusMgr:BufferedOutputWriter:Closed");
            testCase.verifyError(@() writer.open(),"statusMgr:BufferedOutputWriter:Open");
            testCase.verifyFalse(writer.IsOpen);
        end
        function tMissingDeliveryIsReported(testCase)
            writer = unittest.helpers.NoWriteBufferedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('pending');
            testCase.verifyError(@() writer.close(),"statusMgr:BufferedStatusWriter:Delivery");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,0);
        end
        function tDeletedStackStillAllowsFileCleanup(testCase)
            stack = statusMgr.Stack;
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,Stack=stack);
            testCase.addTeardown(@() delete(writer));
            writer.open(); writer.writeText('pending'); delete(stack);
            testCase.verifyError(@() writer.close(),"statusMgr:BufferedFileWriter:Disconnected");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,0);
        end
        function tDeletionDiscardsPendingAndReleasesOwnedStack(testCase)
            writer = statusMgr.util.BufferedStatusWriter(testCase.Filename,FlushInterval=60);
            ownedStack = writer.Stack;
            writer.open(); writer.writeText('pending'); delete(writer);
            testCase.verifyFalse(isvalid(ownedStack));
            testCase.verifyEqual(fileread(testCase.Filename),'');
        end
        function tViewDoesNotKeepAnAbandonedWriterAlive(testCase)
            [view,stack] = makeAbandonedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(view));
            testCase.verifyFalse(isvalid(view));
            testCase.verifyFalse(isvalid(stack));
            testCase.verifyEqual(fileread(testCase.Filename),'');
        end
    end
end
function [view,stack] = makeAbandonedWriter(filename)
writer = statusMgr.util.BufferedStatusWriter(filename,FlushInterval=60);
writer.open(); writer.writeText('pending');
view = writer.View; stack = writer.Stack;
end
