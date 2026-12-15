using System.Text.Json;
using Osmium.Core.Models;

namespace Osmium.App.Services;

internal sealed partial class MessageCenterService
{
    private const int ReadBatchSize = 64;
    private readonly HashSet<long> _cloudIds = [];
    private long _publicThrough;
    private long _privateThrough;
    private long _latestUnread;
    private long _latestUnreadShare;
    private bool _hasSnapshot;
    private bool _supportsReadSync;
    private bool _syncingReads;

    private void ResetReadSync()
    {
        _cloudIds.Clear();
        _publicThrough = _privateThrough = _latestUnread = _latestUnreadShare = 0;
        _hasSnapshot = _supportsReadSync = _syncingReads = false;
    }

    private bool CloudCovers(long id) => id > 0 ? id <= _publicThrough : -id <= _privateThrough;

    private bool Unread(long id)
    {
        if (id is 0 or long.MinValue || _deleted.Contains(id) || CloudCovers(id) || _cloudIds.Contains(id)) return false;
        var state = StateFor(id);
        return Math.Abs(id) > state.ReadThrough && !state.ReadIds.Contains(Math.Abs(id));
    }

    public bool IsUnread(InboxMessage message) => Unread(message.Id);

    private bool HasUnreadAfter(long announcements, long notices)
    {
        if (_supportsReadSync &&
            ((_latestUnread > announcements && Unread(_latestUnread)) ||
             (_latestUnreadShare > notices && Unread(-_latestUnreadShare)))) return true;
        if (!_supportsReadSync && HasMore &&
            (_latest > Math.Max(announcements, _read.ReadThrough) ||
             _latestShare > Math.Max(notices, _shares.ReadThrough))) return true;
        return Messages.Any(item => (item.Id > 0 ? item.Id > announcements : -item.Id > notices) && IsUnread(item));
    }

    private void NotifyNewMessages()
    {
        var incoming = _hasSnapshot ? Messages.FirstOrDefault(item =>
            Math.Abs(item.Id) > StateFor(item.Id).NotifiedThrough && !item.Accepted && IsUnread(item)) : null;
        _hasSnapshot = true;
        if (_latest > _read.NotifiedThrough || _latestShare > _shares.NotifiedThrough)
        {
            _read.NotifiedThrough = Math.Max(_read.NotifiedThrough, _latest);
            _shares.NotifiedThrough = Math.Max(_shares.NotifiedThrough, _latestShare);
            _saveSettings();
        }
        if (incoming != null) _notify(incoming);
    }

    private void MarkRead(InboxMessage message)
    {
        if (!IsUnread(message)) return;
        StateFor(message.Id).ReadIds.Add(Math.Abs(message.Id));
        DismissNotification?.Invoke(message.Id);
        _saveSettings();
        Changed?.Invoke();
        SyncReads();
    }

    public void MarkAllRead()
    {
        if (!CanMarkAllRead || _scope is not { } scope || !IsCurrent(scope)) return;
        static void Mark(MessageCenterReadState state, long latest)
        {
            state.ReadThrough = Math.Max(state.ReadThrough, latest);
            state.SeenThrough = Math.Max(state.SeenThrough, latest);
            state.ReadIds.RemoveWhere(id => id <= state.ReadThrough);
        }
        foreach (var item in Messages.Where(IsUnread)) DismissNotification?.Invoke(item.Id);
        Mark(_read, _latest);
        Mark(_shares, _latestShare);
        _saveSettings();
        Changed?.Invoke();
        SyncReads();
    }

    private bool MergeProgress(MessageReadProgress? progress)
    {
        if (progress is not { Ids: { Length: <= ReadBatchSize } } || !SignedIn ||
            progress.PublicThrough < 0 || progress.PrivateThrough < 0 ||
            progress.LatestUnreadId < 0 || progress.LatestUnreadShareId < 0 ||
            progress.Ids.Any(id => id is 0 or long.MinValue)) return false;
        _supportsReadSync = true;
        _latestUnread = progress.LatestUnreadId;
        _latestUnreadShare = progress.LatestUnreadShareId;
        if (_publicThrough < progress.PublicThrough || _privateThrough < progress.PrivateThrough)
        {
            foreach (var item in Messages.Where(IsUnread))
            {
                if (item.Id > 0 ? item.Id <= progress.PublicThrough : -item.Id <= progress.PrivateThrough)
                    DismissNotification?.Invoke(item.Id);
            }
            _publicThrough = Math.Max(_publicThrough, progress.PublicThrough);
            _privateThrough = Math.Max(_privateThrough, progress.PrivateThrough);
            _cloudIds.RemoveWhere(CloudCovers);
        }
        foreach (long id in progress.Ids)
        {
            if (CloudCovers(id) || _deleted.Contains(id)) continue;
            if (_hasSnapshot && Unread(id)) DismissNotification?.Invoke(id);
            _cloudIds.Add(id);
        }
        return true;
    }

    private bool HasPendingReads => _read.ReadThrough > 0 || _shares.ReadThrough > 0 ||
        _read.ReadIds.Count > 0 || _shares.ReadIds.Count > 0;

    private void SyncReads()
    {
        if (_syncingReads || !_supportsReadSync || !HasPendingReads ||
            _scope is not { UserId: not null } scope || !IsCurrent(scope)) return;
        _syncingReads = true;
        _ = FlushReadsAsync(scope, ScopeVersion, _lifetime.Token);
    }

    private async Task FlushReadsAsync(Scope scope, long version, CancellationToken token)
    {
        int retrySeconds = 3;
        try
        {
            while (version == ScopeVersion && IsCurrent(scope) && HasPendingReads)
            {
                long publicThrough = _read.ReadThrough, privateThrough = _shares.ReadThrough;
                var ids = _read.ReadIds.Concat(_shares.ReadIds.Select(id => -id)).Take(ReadBatchSize).ToArray();
                try
                {
                    var result = await SendAsync<MessageReadProgress>(scope, AccountPath + "/read", true, token,
                        new { publicThrough, privateThrough, ids });
                    if (version != ScopeVersion || !IsCurrent(scope)) return;
                    if (!MergeProgress(result)) throw new InvalidDataException();
                }
                catch (Exception error) when (error is HttpRequestException or OperationCanceledException or
                    JsonException or InvalidDataException)
                {
                    if (version != ScopeVersion || !IsCurrent(scope)) return;
                    await Task.Delay(TimeSpan.FromSeconds(retrySeconds), token);
                    retrySeconds = Math.Min(60, retrySeconds * 2);
                    continue;
                }
                if (_read.ReadThrough <= publicThrough) _read.ReadThrough = 0;
                if (_shares.ReadThrough <= privateThrough) _shares.ReadThrough = 0;
                foreach (long id in ids) StateFor(id).ReadIds.Remove(Math.Abs(id));
                _saveSettings();
                Changed?.Invoke();
                retrySeconds = 3;
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally
        {
            if (version == ScopeVersion) _syncingReads = false;
        }
    }
}
