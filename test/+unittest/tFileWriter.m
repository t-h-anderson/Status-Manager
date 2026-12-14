classdef tFileWriter < matlab.unittest.TestCase
    % Check record order, UTF-8 bytes, buffering and file lifetime.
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
            writer = statusMgr.output.FileWriter(testCase.Filename,BufferLimit=8,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("abc");
            writer.writeText("def");
            testCase.verifyEqual(writer.PendingBytes,6);
            writer.writeText("ghij");
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'abcdefghij');
            testCase.verifyEqual(writer.WriteCount,2);
            testCase.verifyEqual(writer.AcceptedRecords,3);
            testCase.verifyEqual(writer.OpenCount,1);
        end

        function tExactLimitFlushesImmediately(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,BufferLimit=4,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("ab");
            writer.writeText("cd");
            testCase.verifyEqual(writer.PendingBytes,0);
            testCase.verifyEqual(writer.WriteCount,1);
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'abcd');
        end

        function tEmptyOutputWritesNothing(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("");
            writer.flush();
            writer.close();
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'');
            testCase.verifyEqual(writer.WriteCount,0);
        end

        function tOversizedRecordDrainsEarlierText(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,BufferLimit=4,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("a");
            writer.writeText("oversized");
            writer.writeText("z");
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'aoversizedz');
            testCase.verifyLessThanOrEqual(writer.PeakBufferedBytes,4);
            testCase.verifyEqual(writer.WriteCount,3);
        end

        function tUnicodeIsWrittenAsExactUtf8(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,BufferLimit=5);
            testCase.addTeardown(@() delete(writer));
            text = char([945 946 10 20013]);
            writer.open();
            writer.writeText(text);
            writer.close();
            fileId = fopen(testCase.Filename,'rb');
            testCase.addTeardown(@() fclose(fileId));
            testCase.verifyEqual(fread(fileId,Inf,'*uint8')',unicode2native(text,'UTF-8'));
        end

        function tAppendKeepsTheFileOpen(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.fprintf('%s %.2f\n','first',1.25);
            writer.open("a");
            writer.fprintf('second\n');
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first 1.25\nsecond\n'));
            testCase.verifyEqual(writer.OpenCount,1);
            writer.open("a");
            writer.writeText("third");
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),sprintf('first 1.25\nsecond\nthird'));
        end

        function tTruncationRequiresClose(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("discard");
            testCase.verifyError(@() writer.open("w"),"statusMgr:FileWriter:AlreadyOpen");
            writer.close();
            writer.open("w");
            writer.writeText("replacement");
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'replacement');
            testCase.verifyEqual(writer.OpenCount,2);
        end

        function tFailedWriteCannotBeRetried(testCase)
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("pending");
            testCase.verifyError(@() writer.flush(),"test:FileWriter:DiskFailure");
            testCase.verifyError(@() writer.writeText("later"),"test:FileWriter:DiskFailure");
            testCase.verifyError(@() writer.close(),"test:FileWriter:DiskFailure");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,0);
        end

        function tClosedWriterAndInvalidDestination(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename+"/missing.txt");
            testCase.addTeardown(@() delete(writer));
            testCase.verifyError(@() writer.writeText("x"),"statusMgr:FileWriter:Closed");
            testCase.verifyError(@() writer.open(),"statusMgr:FileWriter:Open");
            testCase.verifyFalse(writer.IsOpen);
        end

        function tDeletionDiscardsPendingRecords(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,FlushInterval=60);
            writer.open();
            writer.writeText("pending");
            delete(writer);
            testCase.verifyEqual(fileread(testCase.Filename),'');
        end
        function tRejectedSubmissionDoesNotIncreaseAcceptedCounters(testCase)
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("abc");
            testCase.verifyError(@() writer.writeText(repmat('x',1,300000)),"test:FileWriter:DiskFailure");
            value = writer.statistics();
            testCase.verifyEqual(value.AcceptedRecords,1);
            testCase.verifyEqual(value.AcceptedBytes,3);
            testCase.verifyEqual(value.WrittenBytes,0);
            testCase.verifyEqual(value.PendingBytes,3);
        end
        function tCheckpointAlsoReportsLatchedFailure(testCase)
            writer = unittest.helpers.FailingBufferedWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            testCase.verifyError(@() writer.writeText(repmat('x',1,300000)),"test:FileWriter:DiskFailure");
            testCase.verifyError(@() writer.checkpoint(),"test:FileWriter:DiskFailure");
        end
        function tSkippedDeliveryIsDetected(testCase)
            writer = unittest.helpers.SkippingFileWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("record");
            testCase.verifyError(@() writer.close(),"statusMgr:FileWriter:Delivery");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.LastError.identifier,'statusMgr:FileWriter:Delivery');
        end
        function tNonTextIsRejectedWithoutWriting(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            testCase.verifyError(@() writer.writeText(42),'MATLAB:validators:mustBeTextScalar');
            testCase.verifyError(@() writer.writeText(["a","b"]),'MATLAB:validators:mustBeTextScalar');
            testCase.verifyEqual(writer.AcceptedRecords,0);
        end
    end
end
