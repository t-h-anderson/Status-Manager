classdef NoWriteBufferedWriter < statusMgr.util.BufferedStatusWriter
    % Simulate a view that returns without delivering its result batch.
    methods
        function obj = NoWriteBufferedWriter(filename)
            obj@statusMgr.util.BufferedStatusWriter(filename,FlushInterval=60);
        end
        function writePublishedBatch(~, ~)
        end
    end
end
