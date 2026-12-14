classdef BufferedOutputWriter < handle
    %BUFFEREDOUTPUTWRITER Internal UTF-8 buffer with an owned open file.
    % Explicit close flushes records and reports errors. Deletion discards
    % pending records. WriteFcn wraps each batch write without owning data.
    properties
        WriteFcn (1,:) function_handle {mustBeScalarOrEmpty} = function_handle.empty(1,0)
    end
    properties (SetAccess = private)
        Filename (1,1) string
        BufferLimit (1,1) double
        FlushInterval (1,1) double
        Bytes = 0
        Records = 0
        OpenCount = 0
        WriteCount = 0
        PeakBufferedBytes = 0
        PendingBytes = 0
        IsOpen = false
    end
    properties (Access = private)
        FileId = -1
        Chunks = cell(1,256)
        ChunkCount = 0
        LastFlush
        Failure = []
    end
    methods
        function obj = BufferedOutputWriter(filename, options)
            arguments
                filename (1,1) string
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
            end
            obj.Filename = filename;
            obj.BufferLimit = options.BufferLimit;
            obj.FlushInterval = options.FlushInterval;
        end
        function open(obj, mode)
            arguments
                obj
                mode (1,1) string {mustBeMember(mode,["w","a"])} = "w"
            end
            if obj.IsOpen && mode == "a", return; end
            if obj.IsOpen
                obj.discardPending();
                obj.closeFile();
            end
            [fileId,message] = fopen(obj.Filename,mode+"b");
            if fileId < 0
                obj.IsOpen = false;
                error("statusMgr:BufferedOutputWriter:Open","Cannot open %s: %s",obj.Filename,message);
            end
            obj.FileId = fileId;
            obj.IsOpen = true;
            obj.Failure = [];
            obj.OpenCount = obj.OpenCount + 1;
            obj.LastFlush = tic;
        end
        function count = fprintf(obj, format, varargin)
            count = obj.writeText(sprintf(format,varargin{:}));
        end
        function count = writeText(obj, text)
            arguments
                obj (1,1)
                text (1,1) string
            end
            if ~obj.IsOpen
                error("statusMgr:BufferedOutputWriter:Closed","The output writer is closed.");
            end
            if ~isempty(obj.Failure), rethrow(obj.Failure); end
            bytes = reshape(unicode2native(char(text),'UTF-8'),1,[]);
            count = numel(bytes);
            obj.Bytes = obj.Bytes + count;
            obj.Records = obj.Records + 1;
            if count == 0, return; end
            if count >= obj.BufferLimit
                obj.flush();
                obj.writeBytes(bytes);
                obj.LastFlush = tic;
            else
                if obj.PendingBytes + count > obj.BufferLimit, obj.flush(); end
                obj.ChunkCount = obj.ChunkCount + 1;
                obj.Chunks{obj.ChunkCount} = bytes;
                obj.PendingBytes = obj.PendingBytes + count;
                obj.PeakBufferedBytes = max(obj.PeakBufferedBytes,obj.PendingBytes);
                obj.checkpoint();
            end
        end
        function checkpoint(obj)
            if obj.PendingBytes > 0 && (obj.PendingBytes >= obj.BufferLimit ...
                    || toc(obj.LastFlush) >= obj.FlushInterval)
                obj.flush();
            end
        end
        function flush(obj)
            if ~isempty(obj.Failure), rethrow(obj.Failure); end
            if obj.PendingBytes == 0, return; end
            obj.writeBytes([obj.Chunks{1:obj.ChunkCount}]);
            obj.discardPending();
            obj.LastFlush = tic;
        end
        function close(obj)
            if ~obj.IsOpen, return; end
            try
                obj.flush();
            catch failure
                try
                    obj.finishClose();
                catch closeFailure
                    failure = addCause(failure,closeFailure);
                end
                rethrow(failure);
            end
            obj.finishClose();
        end
        function value = statistics(obj)
            value = struct(Bytes=obj.Bytes,Records=obj.Records,OpenCount=obj.OpenCount, ...
                WriteCount=obj.WriteCount,PeakBufferedBytes=obj.PeakBufferedBytes, ...
                PendingBytes=obj.PendingBytes,BufferLimit=obj.BufferLimit,IsOpen=obj.IsOpen);
        end
        function delete(obj)
            % Explicit close reports failures. Deletion only releases resources.
            obj.discardPending();
            obj.WriteFcn = function_handle.empty(1,0);
            obj.closeFile();
        end
    end
    methods (Access = protected)
        function writeBytes(obj, bytes)
            try
                if isempty(obj.WriteFcn)
                    obj.writeFileBytes(bytes);
                else
                    obj.WriteFcn(@() obj.writeFileBytes(bytes),numel(bytes));
                end
            catch failure
                % A partial write must never be retried and duplicated.
                obj.Failure = failure;
                rethrow(failure);
            end
        end
        function writeFileBytes(obj, bytes)
            count = fwrite(obj.FileId,bytes,'uint8');
            if count ~= numel(bytes)
                error("statusMgr:BufferedOutputWriter:Write","Incomplete write to %s.",obj.Filename);
            end
            [message,number] = ferror(obj.FileId);
            if number ~= 0
                error("statusMgr:BufferedOutputWriter:Write","Writing %s failed: %s",obj.Filename,message);
            end
            obj.WriteCount = obj.WriteCount + 1;
        end
    end
    methods (Access = private)
        function discardPending(obj)
            obj.Chunks(1:obj.ChunkCount) = {[]};
            obj.ChunkCount = 0;
            obj.PendingBytes = 0;
        end
        function finishClose(obj)
            obj.discardPending();
            obj.IsOpen = false;
            obj.closeFile();
        end
        function closeFile(obj)
            obj.IsOpen = false;
            if obj.FileId >= 0
                fileId = obj.FileId;
                obj.FileId = -1;
                if fclose(fileId) ~= 0
                    error("statusMgr:BufferedOutputWriter:Close","Closing %s failed.",obj.Filename);
                end
            end
        end
    end
end
