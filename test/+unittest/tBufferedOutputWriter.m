classdef tBufferedOutputWriter < matlab.unittest.TestCase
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
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,BufferLimit=8,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("abc");
            writer.writeText("def");
            testCase.verifyEqual(writer.PendingBytes,6);
            writer.writeText("ghij");
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'abcdefghij');
            testCase.verifyEqual(writer.WriteCount,2);
            testCase.verifyEqual(writer.Records,3);
            testCase.verifyEqual(writer.OpenCount,1);
        end

        function tExactLimitFlushesImmediately(testCase)
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,BufferLimit=4,FlushInterval=60);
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
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename);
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
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,BufferLimit=4,FlushInterval=60);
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
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,BufferLimit=5);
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
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename);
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

        function tTruncationDiscardsPendingRecords(testCase)
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            writer.writeText("discard");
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
            testCase.verifyError(@() writer.flush(),"test:BufferedOutputWriter:DiskFailure");
            testCase.verifyError(@() writer.writeText("later"),"test:BufferedOutputWriter:DiskFailure");
            testCase.verifyError(@() writer.close(),"test:BufferedOutputWriter:DiskFailure");
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,0);
        end

        function tClosedWriterAndInvalidDestination(testCase)
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename+"/missing.txt");
            testCase.addTeardown(@() delete(writer));
            testCase.verifyError(@() writer.writeText("x"),"statusMgr:BufferedOutputWriter:Closed");
            testCase.verifyError(@() writer.open(),"statusMgr:BufferedOutputWriter:Open");
            testCase.verifyFalse(writer.IsOpen);
        end

        function tDeletionDiscardsPendingRecords(testCase)
            writer = statusMgr.internal.BufferedOutputWriter(testCase.Filename,FlushInterval=60);
            writer.open();
            writer.writeText("pending");
            delete(writer);
            testCase.verifyEqual(fileread(testCase.Filename),'');
        end
    end
end
