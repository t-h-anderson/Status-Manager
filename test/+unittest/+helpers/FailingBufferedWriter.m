classdef FailingBufferedWriter < statusMgr.internal.BufferedOutputWriter
    % Inject a disk-write failure through the normal batch-write method.
    methods
        function obj = FailingBufferedWriter(filename)
            obj@statusMgr.internal.BufferedOutputWriter(filename,FlushInterval=60);
        end
    end
    methods (Access = protected)
        function writeFileBytes(~, ~)
            error("test:BufferedOutputWriter:DiskFailure","Injected disk-write failure.");
        end
    end
end
