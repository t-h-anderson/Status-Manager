classdef FailingBufferedWriter < statusMgr.output.FileWriter
    % Inject a disk-write failure through the normal batch-write method.
    methods
        function obj = FailingBufferedWriter(filename)
            obj@statusMgr.output.FileWriter(filename,FlushInterval=60);
        end
    end
    methods (Access = protected)
        function writeFileBytes(~, ~)
            error("test:FileWriter:DiskFailure","Injected disk-write failure.");
        end
    end
end
