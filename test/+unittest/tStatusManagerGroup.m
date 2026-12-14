classdef tStatusManagerGroup < matlab.unittest.TestCase
    properties
        Group
        Filename
    end
    methods (TestMethodSetup)
        function setup(testCase)
            fixture = testCase.applyFixture(matlab.unittest.fixtures.WorkingFolderFixture);
            testCase.Filename = string(fullfile(fixture.Folder,"results.txt"));
            testCase.Group = statusMgr.util.StatusManagerGroup;
            stack = testCase.Group.Stack;
            testCase.addTeardown(@() delete(stack));
            testCase.addTeardown(@() delete(testCase.Group));
        end
    end
    methods (Test)
        function tEmptyGroupAndNamedLookup(testCase)
            testCase.verifyEmpty(testCase.Group.outputNames());
            view = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(view));
            testCase.Group.addOutput("History",view);
            testCase.verifyEqual(testCase.Group.getOutput("History"),view);
            testCase.verifyEqual(testCase.Group.outputNames(),"History");
            testCase.verifyError(@() testCase.Group.getOutput("Missing"), ...
                "statusMgr:StatusManagerGroup:UnknownOutput");
        end
        function tMixedOutputsAndFilters(testCase)
            view = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(view));
            testCase.Group.addOutput("History",view);
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename);
            outputs = testCase.Group.findOutputs();
            testCase.verifyNumElements(outputs,2);
            testCase.verifyNumElements(testCase.Group.findOutputs(Class="statusMgr.view.RecordingView"),1);
            testCase.verifyEqual(testCase.Group.findOutputs(Instance=view),view);
            testCase.verifyEmpty(testCase.Group.findOutputs(Class="statusMgr.view.Popup"));
        end
        function tSameInstanceCannotHaveTwoNames(testCase)
            view = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(view));
            testCase.Group.addOutput("History",view);
            testCase.verifyError(@() testCase.Group.addOutput("Other",view),"statusMgr:Output:Registered");
            testCase.verifyEqual(testCase.Group.outputNames(),"History");
        end
        function tBorrowedWriterRemovalLeavesPendingData(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            testCase.Group.addOutput("Results",writer);
            testCase.Group.writeData("Results","kept");
            testCase.Group.removeOutput("Results");
            testCase.verifyTrue(writer.IsOpen);
            testCase.verifyEqual(writer.PendingBytes,4);
            writer.close();
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tExplicitCloseFinishesBorrowedWriter(testCase)
            writer = statusMgr.output.FileWriter(testCase.Filename,FlushInterval=60);
            testCase.addTeardown(@() delete(writer));
            writer.open();
            testCase.Group.addOutput("Results",writer);
            testCase.Group.writeData("Results","kept");
            value = testCase.Group.closeOutput("Results");
            testCase.verifyTrue(isvalid(writer));
            testCase.verifyFalse(writer.IsOpen);
            testCase.verifyEqual(value.WrittenBytes,4);
            testCase.verifyEmpty(testCase.Group.outputNames());
        end
        function tOwnedRemovalFlushesAndDeletes(testCase)
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            writer = testCase.Group.getOutput("Results");
            testCase.Group.writeData("Results","kept");
            testCase.Group.removeOutput("Results");
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tAbortDiscardsPendingData(testCase)
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            testCase.Group.writeData("Results","discard");
            testCase.Group.abortOutput("Results");
            testCase.verifyEqual(fileread(testCase.Filename),'');
            testCase.verifyEmpty(testCase.Group.outputNames());
        end
        function tCloseAllAttemptsEveryOutput(testCase)
            first = unittest.helpers.OutputProbe;
            second = unittest.helpers.OutputProbe;
            failing = unittest.helpers.ProbeOutput(first);
            failing.FailClose = true;
            other = unittest.helpers.ProbeOutput(second);
            testCase.Group.addOutput("Failing",failing,Owned=true);
            testCase.Group.addOutput("Other",other,Owned=true);
            testCase.verifyError(@() testCase.Group.closeAll(),"test:Output:Close");
            testCase.verifyEqual(first.CloseCount,1);
            testCase.verifyEqual(second.CloseCount,1);
            testCase.verifyEmpty(testCase.Group.outputNames());
        end
        function tAdditionalCleanupFailureIsAttached(testCase)
            probe = unittest.helpers.OutputProbe;
            failing = unittest.helpers.ProbeOutput(probe);
            failing.FailClose = true;
            failing.FailAbort = true;
            testCase.Group.addOutput("Failing",failing,Owned=true);
            testCase.verifyError(@() testCase.Group.closeAll(),"test:Output:Close");
            testCase.verifyEqual(probe.AbortCount,1);
            testCase.verifyEmpty(testCase.Group.outputNames());
        end
        function tWrongCapabilityIsRejected(testCase)
            view = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(view));
            testCase.Group.addOutput("History",view);
            testCase.verifyError(@() testCase.Group.writeData("History","text"),"statusMgr:Output:NotTextWriter");
            testCase.verifyError(@() testCase.Group.flushOutput("History"),"statusMgr:Output:NotTextWriter");
            testCase.verifyError(@() testCase.Group.outputStatistics("History"),"statusMgr:Output:NotTextWriter");
        end
        function tReentrantOperationsCannotLoseRecords(testCase)
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            writer = testCase.Group.getOutput("Results");
            observer = unittest.helpers.ReentrantObserver(testCase.Group,writer);
            testCase.addTeardown(@() delete(observer));
            testCase.Group.addOutput("Probe",observer);
            testCase.Group.writeData("Results","first");
            testCase.Group.flushOutput("Results");
            testCase.verifyTrue(observer.Reserved);
            testCase.verifyEqual(observer.WriteErrors,"statusMgr:FileWriter:Busy");
            testCase.verifyEqual(observer.ReplacementErrors,"statusMgr:StatusManagerGroup:DuplicateOutput");
            testCase.verifyEqual(observer.CloseErrors,"statusMgr:Output:Busy");
            value = testCase.Group.closeOutput("Results");
            testCase.verifyEqual(value.AcceptedRecords,1);
            testCase.verifyEqual(fileread(testCase.Filename),'first');
        end
        function tNameRemainsReservedDuringClose(testCase)
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            writer = testCase.Group.getOutput("Results");
            testCase.Group.writeData("Results","prefix");
            testCase.Group.flushOutput("Results");
            testCase.Group.writeData("Results","tail");
            observer = unittest.helpers.ReentrantObserver(testCase.Group,writer);
            testCase.addTeardown(@() delete(observer));
            testCase.Group.addOutput("Probe",observer);
            testCase.Group.closeOutput("Results");
            testCase.verifyTrue(observer.Reserved);
            testCase.verifyEqual(observer.ReplacementErrors,"statusMgr:Output:Busy");
            testCase.verifyEqual(fileread(testCase.Filename),'prefixtail');
        end
        function tCloseAllWritesBeforeDisconnectingLog(testCase)
            log = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(log));
            testCase.Group.addOutput("History",log);
            testCase.Group.addFileWriter("Results",Filename=testCase.Filename,FlushInterval=60);
            testCase.Group.writeData("Results","kept");
            testCase.Group.closeAll();
            testCase.verifyEqual(height(log.RecordedStatuses),1);
            testCase.verifyEmpty(log.Stack);
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tBorrowedObserverReboundElsewhereIsKept(testCase)
            view = statusMgr.view.RecordingView(testCase.Group.Stack);
            testCase.addTeardown(@() delete(view));
            other = statusMgr.Stack;
            testCase.addTeardown(@() delete(other));
            testCase.Group.addOutput("History",view);
            view.setStack(other);
            testCase.Group.removeOutput("History");
            testCase.verifyEqual(view.Stack,other);
        end
        function tObserverFailureIsVisibleWithoutPublishingAnotherStatus(testCase)
            observer = unittest.helpers.FailingObserver(testCase.Group.Stack);
            testCase.addTeardown(@() delete(observer));
            testCase.Group.addOutput("Probe",observer);
            testCase.verifyWarning(@() testCase.Group.Stack.addStatus("Info",Message="first"), ...
                "statusMgr:Output:ObserverFailure");
            testCase.verifyEqual(observer.LastError.identifier,'test:Output:Observer');
            testCase.verifyWarningFree(@() testCase.Group.Stack.addStatus("Info",Message="second"));
            testCase.verifyEqual(testCase.Group.Stack.CurrentStatus.Type,statusMgr.StatusType.Info);
        end
    end
end
