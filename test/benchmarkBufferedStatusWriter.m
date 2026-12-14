function report = benchmarkBufferedStatusWriter(options)
%BENCHMARKBUFFEREDSTATUSWRITER Compare complete, checked result-writing runs.
%   report = benchmarkBufferedStatusWriter()
%   Runs two warmups and five measured rounds, rotating writer order.
%   Each run checks every output byte after timing. No solver is required.
arguments
    options.RecordCount (1,1) double {mustBeInteger,mustBePositive} = 10000
    options.Samples (1,1) double {mustBeInteger,mustBePositive} = 5
    options.Warmups (1,1) double {mustBeInteger,mustBeNonnegative} = 2
    options.BufferLimit (1,1) double {mustBeInteger,mustBePositive} = 256*1024
    options.FlushInterval (1,1) double {mustBePositive} = 1
end
folder = fullfile(testroot,"artifacts","buffered-status-performance");
if ~isfolder(folder), mkdir(folder); end
indices = (1:options.RecordCount)';
values = [indices,sin(indices),cos(indices)];
records = cellstr(compose('%8d %16.8e %16.8e\n',values(:,1),values(:,2),values(:,3)));
expected = [records{:}];
modes = ["DirectBuffer","BufferedStatus"];
times = zeros(options.Samples,2);
counters = cell(1,2);
for roundIndex = 1:(options.Warmups+options.Samples)
    order = circshift(1:2,[0,roundIndex-1]);
    for index = order
        filename = fullfile(folder,modes(index)+".txt");
        [seconds,counters{index}] = writeRecords(filename,modes(index),values,options);
        assert(isequal(fileread(filename),expected), ...
            "statusMgr:benchmark:Mismatch","The %s output did not match.",modes(index));
        if roundIndex > options.Warmups
            times(roundIndex-options.Warmups,index) = seconds;
        end
    end
end
medians = median(times,1);
publications = [NaN,counters{2}.PublicationCount];
report = table(modes',medians',repmat(options.Samples,2,1), ...
    [counters{1}.OpenCount;counters{2}.OpenCount], ...
    [counters{1}.WriteCount;counters{2}.WriteCount],publications', ...
    VariableNames=["Mode","MedianSeconds","Samples","OpenCount","WriteCount","PublicationCount"]);
data = struct(MatlabVersion=string(version),RecordCount=options.RecordCount, ...
    BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval, ...
    Warmups=options.Warmups,SampleTimes=times,OutputMatches=true,Results=table2struct(report));
fileId = fopen(fullfile(folder,"results.json"),'w');
if fileId < 0, error("statusMgr:benchmark:Open","Cannot save the benchmark results."); end
cleanup = onCleanup(@() fclose(fileId));
fprintf(fileId,'%s',jsonencode(data,PrettyPrint=true));
disp(report);
end
function [seconds,counters] = writeRecords(filename,mode,values,options)
start = tic;
if mode == "BufferedStatus"
    writer = statusMgr.util.BufferedStatusWriter(filename, ...
        BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval);
else
    writer = statusMgr.internal.BufferedOutputWriter(filename, ...
        BufferLimit=options.BufferLimit,FlushInterval=options.FlushInterval);
end
cleanup = onCleanup(@() delete(writer));
writer.open();
for index = 1:size(values,1)
    writer.fprintf('%8d %16.8e %16.8e\n',values(index,1),values(index,2),values(index,3));
end
writer.close();
seconds = toc(start);
counters = writer.statistics();
end
