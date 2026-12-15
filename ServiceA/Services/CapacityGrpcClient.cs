using Google.Protobuf.WellKnownTypes;
using Grpc.Net.Client;
using ServiceB;

namespace ServiceA.Services;

public class CapacityGrpcClient
{
    private readonly GrpcChannel _channel;
    private readonly CapacityService.CapacityServiceClient _client;

    public CapacityGrpcClient(IConfiguration configuration)
    {
        var address = configuration["CapacityService:Address"]
            ?? throw new InvalidOperationException(
                "CapacityService:Address is not configured.");

        _channel = GrpcChannel.ForAddress(address);
        _client = new CapacityService.CapacityServiceClient(_channel);
    }

    // Get remaining capacity
    public async Task<int> GetAvailability(string resourceId)
    {
        var request = new AvailabilityRequest
        {
            ResourceId = resourceId
        };

        var response = await _client.GetAvailabilityAsync(request);

        return response.RemainingCapacity;
    }

    // Reserve capacity for a transaction
    public async Task<CapacityReply> ReserveCapacity(
        int transactionId,
        string resourceId,
        int credits)
    {
        var request = new ReserveRequest
        {
            TransactionId = transactionId,
            ResourceId = resourceId,
            Credits = credits
        };

        return await _client.ReserveCapacityAsync(request);
    }

    // Adjust an existing reservation
    public async Task<CapacityReply> AdjustCapacity(
        int transactionId,
        int newCredits)
    {
        var request = new AdjustRequest
        {
            TransactionId = transactionId,
            NewCredits = newCredits
        };

        return await _client.AdjustCapacityAsync(request);
    }

    // Release capacity when a transaction is cancelled
    public async Task<CapacityReply> ReleaseCapacity(int transactionId)
    {
        var request = new ReleaseRequest
        {
            TransactionId = transactionId
        };

        return await _client.ReleaseCapacityAsync(request);
    }

    public async Task<CapacityReply> ResetData()
    {
        return await _client.ResetDataAsync(new Empty());
    }
}
