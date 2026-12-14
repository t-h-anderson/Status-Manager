classdef FailingCloseWriter < statusMgr.internal.BufferedOutputWriter
    % Report a close failure after releasing the real file handle.
    methods
        function obj = FailingCloseWriter(filename)
            obj@statusMgr.internal.BufferedOutputWriter(filename,FlushInterval=60);
        end

        function close(obj)
            close@statusMgr.internal.BufferedOutputWriter(obj);
            error("test:BufferedOutputWriter:CloseFailure","Injected file-close failure.");
        end
    end
end
