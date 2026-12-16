classdef FailingCloseWriter < statusMgr.output.FileWriter
    % Report a close failure after releasing the real file handle.
    methods
        function obj = FailingCloseWriter(filename)
            obj@statusMgr.output.FileWriter(filename,FlushInterval=60);
        end

        function close(obj)
            close@statusMgr.output.FileWriter(obj);
            error("test:FileWriter:CloseFailure","Injected file-close failure.");
        end
    end
end
