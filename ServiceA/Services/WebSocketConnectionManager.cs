using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;

namespace ServiceA.Services;

public class WebSocketConnectionManager
{
    private readonly ConcurrentDictionary<WebSocket, string> _subscribers = new();

    private static readonly string[] ValidResources =
    {
        "4223-R1",
        "4223-R2",
        "4223-R3"
    };

    public async Task HandleClientAsync(
        WebSocket socket,
        CapacityGrpcClient client,
        CancellationToken cancellationToken)
    {
        var buffer = new byte[4096];

        try
        {
            while (socket.State == WebSocketState.Open &&
                   !cancellationToken.IsCancellationRequested)
            {
                using var messageStream = new MemoryStream();
                WebSocketReceiveResult result;

                do
                {
                    result = await socket.ReceiveAsync(
                        new ArraySegment<byte>(buffer),
                        cancellationToken);

                    if (result.MessageType == WebSocketMessageType.Close)
                        return;

                    if (result.MessageType != WebSocketMessageType.Text)
                    {
                        await SendAsync(socket, new
                        {
                            type = "error",
                            message = "Only JSON text messages are supported."
                        }, cancellationToken);

                        break;
                    }

                    messageStream.Write(buffer, 0, result.Count);

                } while (!result.EndOfMessage);

                if (result.MessageType != WebSocketMessageType.Text)
                    continue;

                try
                {
                    using var document = JsonDocument.Parse(
                        messageStream.ToArray());

                    var root = document.RootElement;

                    string? type = root.TryGetProperty("type", out var typeElement)
                        ? typeElement.GetString()
                        : null;

                    string? resourceId =
                        root.TryGetProperty("resourceId", out var resourceElement)
                        ? resourceElement.GetString()
                        : null;

                    if (type != "subscribe" ||
                        string.IsNullOrWhiteSpace(resourceId) ||
                        !ValidResources.Contains(resourceId))
                    {
                        await SendAsync(socket, new
                        {
                            type = "error",
                            message = "Invalid subscription request."
                        }, cancellationToken);

                        continue;
                    }

                    await client.GetAvailability(resourceId);

                    _subscribers[socket] = resourceId;

                    await SendAsync(socket, new
                    {
                        type = "subscribed",
                        resourceId,
                        message = "Subscription successful."
                    }, cancellationToken);
                }
                catch (JsonException)
                {
                    await SendAsync(socket, new
                    {
                        type = "error",
                        message = "Invalid JSON."
                    }, cancellationToken);
                }
            }
        }
        catch (WebSocketException)
        {
            // Client disconnected.
        }
        finally
        {
            _subscribers.TryRemove(socket, out _);
        }
    }

    public async Task NotifyAsync(
        int transactionId,
        string resourceId,
        string eventType,
        int remainingCapacity)
    {
        var message = new
        {
            type = "transaction_event",
            transactionId,
            resourceId,
            eventType,
            remainingCapacity
        };

        foreach (var subscriber in _subscribers)
        {
            if (subscriber.Value != resourceId)
                continue;

            var socket = subscriber.Key;

            if (socket.State != WebSocketState.Open)
            {
                _subscribers.TryRemove(socket, out _);
                continue;
            }

            try
            {
                await SendAsync(socket, message, CancellationToken.None);
            }
            catch (WebSocketException)
            {
                _subscribers.TryRemove(socket, out _);
            }
        }
    }

    private static async Task SendAsync(
        WebSocket socket,
        object message,
        CancellationToken cancellationToken)
    {
        string json = JsonSerializer.Serialize(message);
        byte[] bytes = Encoding.UTF8.GetBytes(json);

        await socket.SendAsync(
            new ArraySegment<byte>(bytes),
            WebSocketMessageType.Text,
            true,
            cancellationToken);
    }
}