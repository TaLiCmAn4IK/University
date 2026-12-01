using System.Collections.Concurrent;
using System.Threading.Channels;
using ASPA0011_1.Models;

namespace ASPA0011_1.Services;

public class ChannelService
{
    private class ChannelWrapper
    {
        public ChannelInfo Info { get; set; } = null!;
        public Channel<string> MessageChannel { get; set; } = null!;
        public ConcurrentQueue<string> PeekQueue { get; set; } = new();
    }

    private readonly ConcurrentDictionary<Guid, ChannelWrapper> _channels = new();

    public int WaitEnqueue { get; set; } = 10;

    public IEnumerable<ChannelInfo> GetAllChannels()
    {
        return _channels.Values.Select(c => c.Info).ToList();
    }

    public ChannelInfo? GetChannelById(Guid id)
    {
        if (_channels.TryGetValue(id, out var wrapper))
        {
            return wrapper.Info;
        }
        return null;
    }

    public ChannelInfo CreateChannel(string name, string description, string initialState)
    {
        var id = Guid.NewGuid();
        var info = new ChannelInfo
        {
            Id = id,
            Name = name,
            Description = description,
            State = initialState.ToUpper() == "CLOSED" ? "CLOSED" : "ACTIVE"
        };

        var msgChannel = Channel.CreateUnbounded<string>(new UnboundedChannelOptions
        {
            SingleReader = false,
            SingleWriter = false
        });

        var wrapper = new ChannelWrapper
        {
            Info = info,
            MessageChannel = msgChannel
        };

        if (info.State == "CLOSED")
        {
            wrapper.MessageChannel.Writer.Complete();
        }

        _channels[id] = wrapper;
        return info;
    }

    public bool CloseChannel(Guid id)
    {
        if (_channels.TryGetValue(id, out var wrapper) && wrapper.Info.State != "CLOSED")
        {
            wrapper.Info.State = "CLOSED";
            wrapper.MessageChannel.Writer.Complete();
            return true;
        }
        return false;
    }

    public bool OpenChannel(Guid id)
    {
        if (_channels.TryGetValue(id, out var wrapper) && wrapper.Info.State != "ACTIVE")
        {
            wrapper.Info.State = "ACTIVE";
            var newMsgChannel = Channel.CreateUnbounded<string>();
            wrapper.MessageChannel = newMsgChannel;
            return true;
        }
        return false;
    }

    public void CloseAllChannels()
    {
        foreach (var key in _channels.Keys)
        {
            CloseChannel(key);
        }
    }

    public void OpenAllChannels()
    {
        foreach (var key in _channels.Keys)
        {
            OpenChannel(key);
        }
    }

    public bool DeleteChannel(Guid id)
    {
        return _channels.TryRemove(id, out _);
    }

    public void DeleteAllChannels()
    {
        _channels.Clear();
    }

    public void DeleteClosedChannels()
    {
        var closedIds = _channels.Where(c => c.Value.Info.State == "CLOSED").Select(c => c.Key).ToList();
        foreach (var id in closedIds)
        {
            _channels.TryRemove(id, out _);
        }
    }

    public (bool exists, bool isActive) GetChannelStatus(Guid id)
    {
        if (!_channels.TryGetValue(id, out var wrapper)) return (false, false);
        return (true, wrapper.Info.State == "ACTIVE");
    }

    public async Task<bool> EnqueueMessageAsync(Guid id, string jsonData)
    {
        if (!_channels.TryGetValue(id, out var wrapper)) return false;

        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(WaitEnqueue));
        try
        {
            await wrapper.MessageChannel.Writer.WriteAsync(jsonData, cts.Token);
            wrapper.PeekQueue.Enqueue(jsonData);
            return true;
        }
        catch (OperationCanceledException)
        {
            throw new TimeoutException($"Превышено время ожидания WaitEnqueue ({WaitEnqueue} сек) для канала {id}");
        }
    }

    public async Task<string?> DequeueMessageAsync(Guid id)
    {
        if (!_channels.TryGetValue(id, out var wrapper)) return null;

        if (await wrapper.MessageChannel.Reader.WaitToReadAsync())
        {
            if (wrapper.MessageChannel.Reader.TryRead(out var item))
            {
                wrapper.PeekQueue.TryDequeue(out _);
                return item;
            }
        }
        return null;
    }

    public string? PeekMessage(Guid id)
    {
        if (!_channels.TryGetValue(id, out var wrapper)) return null;

        if (wrapper.PeekQueue.TryPeek(out var item))
        {
            return item;
        }
        return null;
    }
}