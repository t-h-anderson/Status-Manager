classdef tStatusManager < matlab.unittest.TestCase
    properties
        Filename
    end
    methods (TestMethodSetup)
        function setup(testCase)
            fixture = testCase.applyFixture(matlab.unittest.fixtures.WorkingFolderFixture);
            testCase.Filename = string(fullfile(fixture.Folder,"results.txt"));
            isolation = statusMgr.util.StatusManager.isolate();
            testCase.addTeardown(@() delete(isolation));
        end
    end
    methods (Test)
        function tMakeReturnsStack(testCase)
            stack = statusMgr.util.StatusManager.make("Editor");
            testCase.verifyClass(stack,"statusMgr.Stack");
            testCase.verifyEqual(statusMgr.util.StatusManager.make("Editor"),stack);
            testCase.verifyEmpty(statusMgr.util.StatusManager.findOutputs("Editor"));
        end
        function tGetDefaultAndNamedGroups(testCase)
            first = statusMgr.util.StatusManager.get();
            second = statusMgr.util.StatusManager.make("Editor");
            testCase.verifyNotEqual(first,second);
            testCase.verifyEqual(statusMgr.util.StatusManager.get("Editor"),second);
            testCase.verifyClass(statusMgr.util.StatusManager.get("Editor",Type="StatusManagerGroup"), ...
                "statusMgr.util.StatusManagerGroup");
            testCase.verifyError(@() statusMgr.util.StatusManager.get("Missing"), ...
                "statusMgr:StatusManager:unknownGroup");
        end
        function tNamedFactoriesShareRegistry(testCase)
            import statusMgr.util.StatusManager
            StatusManager.make("Editor");
            StatusManager.addCommandWindow("Editor","Terminal",ShowRunning=false);
            StatusManager.addFileLog("Editor","Log",LogFolder=fileparts(testCase.Filename), ...
                Format="json-lines",LogFilename="status.jsonl");
            StatusManager.addFileWriter("Editor","Results",Filename=testCase.Filename);
            testCase.verifyNumElements(StatusManager.findOutputs("Editor"),3);
            testCase.verifyClass(StatusManager.getOutput("Editor","Terminal"),"statusMgr.view.CommandWindow");
            testCase.verifyClass(StatusManager.getOutput("Editor","Results"),"statusMgr.output.FileWriter");
            testCase.verifyTrue(StatusManager.hasOutput("Editor","Log"));
            testCase.verifyNumElements(StatusManager.findOutputs("Editor",Class="statusMgr.output.TextWriter"),1);
        end
        function tNamedPopupFactory(testCase)
            import statusMgr.util.StatusManager
            figure = uifigure(Visible="off");
            testCase.addTeardown(@() delete(figure));
            StatusManager.make("Editor");
            StatusManager.addPopup("Editor","Popup",Parent=figure);
            testCase.verifyEqual(StatusManager.getOutput("Editor","Popup").Parent,figure);
        end
        function tFactoriesRejectDuplicatesBeforeTouchingFile(testCase)
            import statusMgr.util.StatusManager
            StatusManager.make("Editor");
            StatusManager.addFileWriter("Editor","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("Editor","Results","kept");
            testCase.verifyError(@() StatusManager.addFileLog("Editor","Results", ...
                LogFolder=fileparts(testCase.Filename),LogFilename="results.txt"), ...
                "statusMgr:StatusManagerGroup:DuplicateOutput");
            StatusManager.closeOutput("Editor","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tBorrowedObserverCanBeTransferred(testCase)
            import statusMgr.util.StatusManager
            first = StatusManager.make("First");
            second = StatusManager.make("Second");
            view = statusMgr.view.RecordingView(first);
            testCase.addTeardown(@() delete(view));
            StatusManager.addOutput("First","History",view);
            testCase.verifyError(@() StatusManager.addOutput("Second","History",view), ...
                "statusMgr:Output:Registered");
            StatusManager.removeOutput("First","History");
            StatusManager.addOutput("Second","History",view);
            testCase.verifyEqual(view.Stack,second);
        end
        function tClearKeepsStacksAndClosesOwnedOutputs(testCase)
            import statusMgr.util.StatusManager
            stack = StatusManager.make("Editor");
            testCase.addTeardown(@() delete(stack));
            StatusManager.addFileWriter("Editor","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("Editor","Results","kept");
            writer = StatusManager.getOutput("Editor","Results");
            StatusManager.clear("Editor");
            testCase.verifyTrue(isvalid(stack));
            testCase.verifyFalse(isvalid(writer));
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
        end
        function tClearNamedGroupLeavesOthers(testCase)
            import statusMgr.util.StatusManager
            first = StatusManager.make("First");
            testCase.addTeardown(@() delete(first));
            second = StatusManager.make("Second");
            StatusManager.clear("First");
            testCase.verifyEqual(StatusManager.get("Second"),second);
            testCase.verifyError(@() StatusManager.clear("Missing"),"statusMgr:StatusManager:unknownGroup");
        end
        function tShutdownFlushesBeforeDeletingStacks(testCase)
            import statusMgr.util.StatusManager
            stack = StatusManager.make("Editor");
            StatusManager.addFileWriter("Editor","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("Editor","Results","kept");
            StatusManager.shutdown();
            testCase.verifyFalse(isvalid(stack));
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
            testCase.verifyWarningFree(@() StatusManager.shutdown());
        end
        function tScopedRegistrationKeepsBorrowedObserver(testCase)
            import statusMgr.util.StatusManager
            stack = StatusManager.make("Editor");
            view = statusMgr.view.RecordingView(stack);
            testCase.addTeardown(@() delete(view));
            cleanup = StatusManager.addOutputScoped("Editor","History",view);
            delete(cleanup);
            testCase.verifyFalse(StatusManager.hasOutput("Editor","History"));
            testCase.verifyTrue(isvalid(view));
            testCase.verifyEmpty(view.Stack);
        end
        function tIsolationKeepsActiveWriterAndObserver(testCase)
            import statusMgr.util.StatusManager
            stack = StatusManager.make("Existing");
            StatusManager.addFileWriter("Existing","Results",Filename=testCase.Filename,FlushInterval=60);
            writer = StatusManager.getOutput("Existing","Results");
            view = statusMgr.view.RecordingView(stack);
            testCase.addTeardown(@() delete(view));
            StatusManager.addOutput("Existing","History",view);
            StatusManager.writeData("Existing","Results","before");
            isolated = StatusManager.isolate();
            StatusManager.make("Temporary");
            StatusManager.clear();
            testCase.verifyTrue(writer.IsOpen);
            stack.addStatus("Info",Message="still attached");
            delete(isolated);
            testCase.verifyEqual(StatusManager.get("Existing"),stack);
            testCase.verifyEqual(StatusManager.getOutput("Existing","Results"),writer);
            testCase.verifyEqual(view.RecordedStatuses.Message,"still attached");
            StatusManager.writeData("Existing","Results","after");
            StatusManager.closeOutput("Existing","Results");
            testCase.verifyEqual(fileread(testCase.Filename),'beforeafter');
        end
        function tBusyPrecheckLeavesAllGroupsIntact(testCase)
            import statusMgr.util.StatusManager
            StatusManager.make("First");
            StatusManager.make("Second");
            probe = unittest.helpers.OutputProbe;
            output = unittest.helpers.ProbeOutput(probe);
            output.Busy = true;
            testCase.addTeardown(@() delete(output));
            StatusManager.addOutput("Second","Busy",unittest.helpers.ProbeOutput(probe));
            busy = StatusManager.getOutput("Second","Busy");
            busy.Busy = true;
            testCase.verifyError(@() StatusManager.clear(),"statusMgr:Output:Busy");
            testCase.verifyClass(StatusManager.get("First"),"statusMgr.Stack");
            testCase.verifyTrue(StatusManager.hasOutput("Second","Busy"));
            busy.Busy = false;
        end
        function tClearAttemptsOtherGroupsAfterCloseFailure(testCase)
            import statusMgr.util.StatusManager
            first = StatusManager.make("First");
            second = StatusManager.make("Second");
            testCase.addTeardown(@() delete(first));
            testCase.addTeardown(@() delete(second));
            probe = unittest.helpers.OutputProbe;
            failing = unittest.helpers.ProbeOutput(probe);
            failing.FailClose = true;
            StatusManager.addOutput("First","Failing",failing,Owned=true);
            StatusManager.addFileWriter("Second","Results",Filename=testCase.Filename,FlushInterval=60);
            StatusManager.writeData("Second","Results","kept");
            testCase.verifyError(@() StatusManager.clear(),"test:Output:Close");
            testCase.verifyEqual(probe.CloseCount,1);
            testCase.verifyEqual(fileread(testCase.Filename),'kept');
            testCase.verifyError(@() StatusManager.get("Second"),"statusMgr:StatusManager:unknownGroup");
        end
    end
end
