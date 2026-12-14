using System.Diagnostics;
using Osmium.Core.Network;

namespace Osmium.App.Views;

internal enum FileJobState { Queued, Transferring, Completed, Failed, Cancelled }

internal sealed record FileJobSnapshot(long Id, long Batch, string Name, bool Upload, string Source, string Destination,
    long Size, long Bytes, FileJobState State, double Speed, string? Error)
{
    public bool Active => State is FileJobState.Transferring or FileJobState.Queued;
}

internal sealed class FileWorkspaceQueue(FileWorkspace initialWorkspace, int initialParallelism) : IAsyncDisposable
{
    private sealed class Job(long id, long batch, bool upload, string name, string source, string target, string displayTarget,
        long size)
    {
        public readonly long Id = id;
        public readonly long Batch = batch;
        public readonly bool Upload = upload;
        public readonly string Name = name;
        public readonly string Source = source;
        public readonly string Target = target;
        public readonly long Size = size;
        public readonly TransferRate Rate = new();
        public readonly string Ticket = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(32));
        public bool Cancelled;
        public IDisposable? DownloadFolder;
        public string Destination = displayTarget;
        public long Bytes;
        public FileJobState State;
        public CancellationTokenSource? Stop;
        public string? Error;
    }

    private readonly object _sync = new();
    private readonly List<Job> _jobs = [];
    private readonly Queue<Job> _pending = new();
    private int _parallelism = Math.Clamp(initialParallelism, 1, FileWorkspace.MaxParallelFiles);
    private long _nextId;
    private long _batch;
    private int _running;
    private bool _closed;
    private FileWorkspace? _workspace = initialWorkspace;
    private TaskCompletionSource? _paused;

    public Task PauseAsync()
    {
        lock (_sync)
        {
            _workspace = null;
            if (_running == 0) return Task.CompletedTask;
            _paused = new(TaskCreationOptions.RunContinuationsAsynchronously);
            foreach (var job in _jobs) job.Stop?.Cancel();
            return _paused.Task;
        }
    }

    public void Resume(FileWorkspace workspace)
    {
        lock (_sync)
        {
            if (_closed) return;
            _workspace = workspace;
            _paused = null;
            StartAvailableLocked();
        }
    }
    private readonly TaskCompletionSource _drained = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public void SetParallelism(int value)
    {
        lock (_sync)
        {
            _parallelism = Math.Clamp(value, 1, FileWorkspace.MaxParallelFiles);
            StartAvailableLocked();
        }
    }

    public void Enqueue(bool upload, IEnumerable<(string Name, string Source, string Target, string DisplayTarget,
        long Size)> files, List<(string Source, string Reason)>? skipped = null)
    {
        lock (_sync)
        {
            if (_closed) return;
            if (!_jobs.Any(job => job.State is FileJobState.Queued or FileJobState.Transferring)) _batch++;
            if (skipped != null)
            {
                foreach (var (source, reason) in skipped)
                    _jobs.Add(new Job(++_nextId, _batch, upload, Path.GetFileName(source), source, "", "", 0)
                        { State = FileJobState.Failed, Error = reason });
            }
            foreach (var file in files)
            {
                var job = new Job(++_nextId, _batch, upload, file.Name, file.Source, file.Target, file.DisplayTarget, file.Size);
                if (!upload) job.DownloadFolder = FileWorkspace.DeferFolderReveal(file.Target);
                _jobs.Add(job);
                _pending.Enqueue(job);
            }
            StartAvailableLocked();
        }
    }

    public FileJobSnapshot[] Snapshot()
    {
        lock (_sync)
        {
            return _jobs.Select(job =>
            {
                long bytes = Interlocked.Read(ref job.Bytes);
                return new FileJobSnapshot(job.Id, job.Batch, job.Name, job.Upload, job.Source,
                    Volatile.Read(ref job.Destination), job.Size, bytes, job.State,
                    job.State == FileJobState.Transferring ? job.Rate.Measure(bytes) : 0, job.Error);
            }).ToArray();
        }
    }

    public void Cancel(long? id = null)
    {
        lock (_sync)
        {
            foreach (var job in _jobs)
            {
                if (id != null && job.Id != id) continue;
                if (job.State == FileJobState.Queued)
                {
                    job.State = FileJobState.Cancelled;
                    job.DownloadFolder?.Dispose();
                }
                job.Cancelled = true;
                if (job.State == FileJobState.Transferring) job.Stop?.Cancel();
            }
        }
    }

    public void ClearFinished()
    {
        lock (_sync)
            _jobs.RemoveAll(job => job.State is FileJobState.Completed or FileJobState.Cancelled or FileJobState.Failed);
    }

    private void StartAvailableLocked()
    {
        if (_closed || _workspace is not { } workspace) return;
        while (_running < _parallelism && _pending.TryDequeue(out var job))
        {
            if (job.State != FileJobState.Queued) continue;
            job.State = FileJobState.Transferring;
            job.Stop = new CancellationTokenSource();
            _running++;
            _ = Task.Run(() => TransferAsync(workspace, job, job.Stop));
        }
    }

    private async Task TransferAsync(FileWorkspace workspace, Job job, CancellationTokenSource stop)
    {
        var state = FileJobState.Completed;
        string? error = null;
        try
        {
            void Progress(long received) => Interlocked.Exchange(ref job.Bytes, received);
            void Destination(string path) => Volatile.Write(ref job.Destination, path);
            string result = job.Upload
                ? await workspace.UploadAsync(job.Source, job.Target, job.Size, Progress, Destination, stop.Token, job.Ticket)
                : await workspace.DownloadAsync(job.Source, job.Target, job.Size, Progress, Destination, stop.Token, job.Ticket);
            Destination(result);
            Progress(job.Size);
        }
        catch (OperationCanceledException) { state = FileJobState.Cancelled; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            state = FileJobState.Failed;
            error = (ex as FileWorkspaceException)?.Code ?? "io";
        }
        finally
        {
            lock (_sync)
            {
                if (_workspace == null && !_closed && !job.Cancelled && state != FileJobState.Completed &&
                    error is null or "transfer" or "timeout" or "unsupported")
                {
                    job.State = FileJobState.Queued;
                    _pending.Enqueue(job);
                }
                else
                {
                    job.State = state;
                    job.Error = error;
                    job.DownloadFolder?.Dispose();
                }
                job.Stop = null;
                stop.Dispose();
                _running--;
                if (_running == 0) _paused?.TrySetResult();
                if (_closed && _running == 0) _drained.TrySetResult();
                StartAvailableLocked();
            }
        }
    }

    public ValueTask DisposeAsync()
    {
        lock (_sync)
        {
            _closed = true;
            Cancel();
            if (_running == 0) _drained.TrySetResult();
            return new ValueTask(_drained.Task);
        }
    }

    private sealed class TransferRate
    {
        private long _timestamp = Stopwatch.GetTimestamp();
        private long _bytes;
        private double _speed;

        public double Measure(long bytes)
        {
            var now = Stopwatch.GetTimestamp();
            double elapsed = Stopwatch.GetElapsedTime(_timestamp, now).TotalSeconds;
            if (elapsed < 0.3) return _speed;
            double instant = Math.Max(0, bytes - _bytes) / elapsed;
            double weight = 1 - Math.Exp(-elapsed / 1.4);
            _speed += (instant - _speed) * weight;
            _bytes = bytes;
            _timestamp = now;
            return _speed;
        }
    }
}
