classdef FileWriter < statusMgr.output.TextWriter
    %FILEWRITER Write exact UTF-8 records through an owned buffered stream.
    % writer = statusMgr.output.FileWriter(filename) creates a closed writer.
    % Open once, call writeText for each record, then close to flush the final
    % batch. Abort and deletion discard pending bytes. Failed writes are never
    % retried. Counters distinguish accepted data from successful file writes.
    properties (SetAccess = private)
        Filename (1,1) string
        BufferLimit (1,1) double
        FlushInterval (1,1) double
        AcceptedBytes = 0
        AcceptedRecords = 0
        WrittenBytes = 0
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
        LastFlush = []
        Failure = []
        Busy = false
        Context = []
    end
    methods
        function obj = FileWriter(filename, options)
            arguments
                filename {mustBeTextScalar,mustBeNonmissing}
                options.BufferLimit (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 256*1024
                options.FlushInterval (1,1) double {mustBePositive,mustBeFinite} = 1
            end
            obj.Filename = string(filename);
            if strlength(obj.Filename) == 0
                error("statusMgr:FileWriter:Filename","A filename cannot be empty.");
            end
            obj.BufferLimit = options.BufferLimit;
            obj.FlushInterval = options.FlushInterval;
        end
        function open(obj, mode)
            %OPEN Open the stream for writing or appending.
            arguments
                obj (1,1)
                mode (1,1) string {mustBeMember(mode,["w","a"])} = "w"
            end
            obj.assertIdle();
            if obj.IsOpen
                if mode == "a", return; end
                error("statusMgr:FileWriter:AlreadyOpen","Close or abort the writer before truncating its file.");
            end
            [fileId,message] = fopen(obj.Filename,mode+"b");
            if fileId < 0
                cause = MException("statusMgr:FileWriter:Open","Cannot open %s: %s",obj.Filename,message);
                obj.rememberFailure(cause);
                throw(cause);
            end
            obj.FileId = fileId;
            obj.IsOpen = true;
            obj.Failure = [];
            obj.OpenCount = obj.OpenCount + 1;
            obj.LastFlush = tic;
        end
        function count = fprintf(obj, format, varargin)
            %FPRINTF Format and accept one text record.
            count = obj.writeText(sprintf(format,varargin{:}));
        end
        function count = writeText(obj, text)
            %WRITETEXT Accept one scalar text record without adding a newline.
            arguments
                obj (1,1)
                text {mustBeTextScalar,mustBeNonmissing}
            end
            obj.assertWritable();
            obj.Busy = true;
            cleanup = onCleanup(@() obj.releaseBusy());
            bytes = reshape(unicode2native(char(string(text)),'UTF-8'),1,[]);
            count = numel(bytes);
            if count >= obj.BufferLimit || obj.PendingBytes + count > obj.BufferLimit
                obj.flushPending();
            end
            obj.AcceptedBytes = obj.AcceptedBytes + count;
            obj.AcceptedRecords = obj.AcceptedRecords + 1;
            if count == 0, return; end
            if count >= obj.BufferLimit
                obj.writeBatch(bytes);
                obj.LastFlush = tic;
                return
            end
            obj.ChunkCount = obj.ChunkCount + 1;
            obj.Chunks{obj.ChunkCount} = bytes;
            obj.PendingBytes = obj.PendingBytes + count;
            obj.PeakBufferedBytes = max(obj.PeakBufferedBytes,obj.PendingBytes);
            if obj.isDue(), obj.flushPending(); end
        end
        function flush(obj)
            %FLUSH Write all pending records immediately.
            obj.assertWritable();
            obj.Busy = true;
            cleanup = onCleanup(@() obj.releaseBusy());
            obj.flushPending();
        end
        function checkpoint(obj)
            %CHECKPOINT Flush pending records after the configured interval.
            obj.assertWritable();
            obj.Busy = true;
            cleanup = onCleanup(@() obj.releaseBusy());
            if obj.isDue(), obj.flushPending(); end
        end
        function close(obj)
            %CLOSE Flush and close the stream, preserving any original failure.
            obj.assertIdle();
            if ~obj.IsOpen, return; end
            obj.Busy = true;
            cleanup = onCleanup(@() obj.releaseBusy());
            failure = [];
            try
                if ~isempty(obj.Failure), rethrow(obj.Failure); end
                obj.flushPending();
            catch cause
                failure = cause;
            end
            obj.discardPending();
            try
                obj.closeFile();
            catch cause
                failure = statusMgr.output.FileWriter.combine(failure,cause);
            end
            if ~isempty(failure)
                obj.rememberFailure(failure);
                rethrow(failure);
            end
        end
        function abort(obj)
            %ABORT Close the stream and discard pending records.
            obj.assertIdle();
            obj.discardPending();
            obj.closeFile();
        end
        function tf = isBusy(obj)
            tf = obj.Busy;
        end
        function value = statistics(obj)
            %STATISTICS Return accepted, written and pending data counters.
            value = struct(AcceptedBytes=obj.AcceptedBytes,AcceptedRecords=obj.AcceptedRecords, ...
                WrittenBytes=obj.WrittenBytes,OpenCount=obj.OpenCount,WriteCount=obj.WriteCount, ...
                PeakBufferedBytes=obj.PeakBufferedBytes,PendingBytes=obj.PendingBytes, ...
                BufferLimit=obj.BufferLimit,IsOpen=obj.IsOpen);
        end
        function delete(obj)
            obj.discardPending();
            obj.Context = [];
            try
                obj.closeFile();
            catch cause
                obj.rememberFailure(cause);
            end
        end
    end
    methods (Access = ?statusMgr.util.StatusManagerGroup)
        function setContext(obj, context)
            obj.Context = context;
        end
    end
    methods (Access = protected)
        function writeFileBytes(obj, bytes)
            count = fwrite(obj.FileId,bytes,'uint8');
            if count ~= numel(bytes)
                error("statusMgr:FileWriter:Write","Incomplete write to %s.",obj.Filename);
            end
            [message,number] = ferror(obj.FileId);
            if number ~= 0
                error("statusMgr:FileWriter:Write","Writing %s failed: %s",obj.Filename,message);
            end
            obj.WriteCount = obj.WriteCount + 1;
            obj.WrittenBytes = obj.WrittenBytes + count;
        end
    end
    methods (Access = private)
        function assertIdle(obj)
            if obj.Busy
                error("statusMgr:FileWriter:Busy","The writer is already processing a record or finalizing a batch.");
            end
        end
        function assertWritable(obj)
            obj.assertIdle();
            if ~isempty(obj.Failure), rethrow(obj.Failure); end
            if ~obj.IsOpen
                error("statusMgr:FileWriter:Closed","The output writer is closed.");
            end
        end
        function releaseBusy(obj)
            if isvalid(obj), obj.Busy = false; end
        end
        function tf = isDue(obj)
            tf = obj.PendingBytes > 0 && (obj.PendingBytes >= obj.BufferLimit ...
                || toc(obj.LastFlush) >= obj.FlushInterval);
        end
        function flushPending(obj)
            if obj.PendingBytes == 0, return; end
            obj.writeBatch([obj.Chunks{1:obj.ChunkCount}]);
            obj.discardPending();
            obj.LastFlush = tic;
        end
        function writeBatch(obj, bytes)
            status = [];
            if ~isempty(obj.Context), status = obj.Context.begin(numel(bytes)); end
            failure = [];
            expectedWrites = obj.WriteCount + 1;
            try
                obj.writeFileBytes(bytes);
                if obj.WriteCount ~= expectedWrites
                    error("statusMgr:FileWriter:Delivery","The file operation did not write exactly one batch.");
                end
            catch cause
                obj.Failure = cause;
                obj.rememberFailure(cause);
                failure = cause;
            end
            if ~isempty(obj.Context), obj.Context.finish(status,failure); end
            if ~isempty(failure), rethrow(failure); end
        end
        function discardPending(obj)
            obj.Chunks(1:obj.ChunkCount) = {[]};
            obj.ChunkCount = 0;
            obj.PendingBytes = 0;
        end
        function closeFile(obj)
            obj.IsOpen = false;
            if obj.FileId < 0, return; end
            fileId = obj.FileId;
            obj.FileId = -1;
            if fclose(fileId) ~= 0
                cause = MException("statusMgr:FileWriter:Close","Closing %s failed.",obj.Filename);
                obj.rememberFailure(cause);
                throw(cause);
            end
        end
    end
    methods (Static, Access = private)
        function failure = combine(failure, cause)
            if isempty(failure), failure = cause; else, failure = addCause(failure,cause); end
        end
    end
end
