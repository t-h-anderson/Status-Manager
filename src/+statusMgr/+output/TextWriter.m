classdef (Abstract) TextWriter < statusMgr.output.Output
    %TEXTWRITER Contract for outputs that accept explicit text records.
    methods (Abstract)
        count = writeText(obj, text)
        flush(obj)
        checkpoint(obj)
        value = statistics(obj)
    end
end
