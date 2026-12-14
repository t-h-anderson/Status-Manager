classdef SkippingFileWriter < statusMgr.output.FileWriter
    methods
        function obj = SkippingFileWriter(filename)
            obj@statusMgr.output.FileWriter(filename);
        end
    end
    methods (Access = protected)
        function writeFileBytes(~, ~)
        end
    end
end
