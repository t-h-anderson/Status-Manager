classdef FailingBufferedWriter < statusMgr.util.BufferedStatusWriter
    % Inject a file failure after publication to check the real view path.
    methods
        function obj = FailingBufferedWriter(filename)
            obj@statusMgr.util.BufferedStatusWriter(filename,FlushInterval=60);
        end
    end
    methods (Access = protected)
        function writeFileBytes(~, ~)
            error("test:BufferedStatusWriter:DiskFailure","Injected disk-write failure.");
        end
    end
end
