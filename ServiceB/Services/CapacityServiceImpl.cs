
using Grpc.Core;
using Google.Protobuf.WellKnownTypes;

namespace ServiceB.Services;

public class CapacityServiceImpl : CapacityService.CapacityServiceBase
{
    private static readonly object Sync = new();

    private static readonly Dictionary<string, int> InitialCapacities = new()
    {
        { "4223-R1", 4243 },
        { "4223-R2", 4248 },
        { "4223-R3", 4253 }
    };

    private static Dictionary<string, int> Capacities =
        new(InitialCapacities);

    private static readonly Dictionary<int, (string ResourceId, int Credits)>
        Reservations = new();

    public override Task<CapacityReply> ReserveCapacity(
        ReserveRequest request, ServerCallContext context)
    {
        lock (Sync)
        {
            if (!Capacities.ContainsKey(request.ResourceId))
                return Task.FromResult(Failure("Invalid resource ID."));

            if (request.Credits <= 0)
                return Task.FromResult(Failure("Credits must be greater than zero."));

            if (Reservations.ContainsKey(request.TransactionId))
                return Task.FromResult(Failure("Transaction already reserved."));

            if (Capacities[request.ResourceId] < request.Credits)
                return Task.FromResult(Failure("Insufficient capacity."));

            Capacities[request.ResourceId] -= request.Credits;

            Reservations[request.TransactionId] =
                (request.ResourceId, request.Credits);

            return Task.FromResult(new CapacityReply
            {
                Success = true,
                Message = "Capacity reserved successfully.",
                RemainingCapacity = Capacities[request.ResourceId]
            });
        }
    }

    public override Task<CapacityReply> AdjustCapacity(
        AdjustRequest request, ServerCallContext context)
    {
        lock (Sync)
        {
            if (!Reservations.TryGetValue(request.TransactionId, out var reservation))
                return Task.FromResult(Failure("Reservation not found."));

            if (request.NewCredits <= 0)
                return Task.FromResult(Failure("Credits must be greater than zero."));

            int difference = request.NewCredits - reservation.Credits;

            if (difference > 0 &&
                Capacities[reservation.ResourceId] < difference)
                return Task.FromResult(Failure("Insufficient capacity."));

            Capacities[reservation.ResourceId] -= difference;

            Reservations[request.TransactionId] =
                (reservation.ResourceId, request.NewCredits);

            return Task.FromResult(new CapacityReply
            {
                Success = true,
                Message = "Reservation adjusted successfully.",
                RemainingCapacity = Capacities[reservation.ResourceId]
            });
        }
    }

    public override Task<CapacityReply> ReleaseCapacity(
        ReleaseRequest request, ServerCallContext context)
    {
        lock (Sync)
        {
            if (!Reservations.TryGetValue(request.TransactionId, out var reservation))
                return Task.FromResult(
                    Failure("Reservation not found or already released."));

            Capacities[reservation.ResourceId] += reservation.Credits;
            Reservations.Remove(request.TransactionId);

            return Task.FromResult(new CapacityReply
            {
                Success = true,
                Message = "Capacity released successfully.",
                RemainingCapacity = Capacities[reservation.ResourceId]
            });
        }
    }

    public override Task<AvailabilityReply> GetAvailability(
        AvailabilityRequest request, ServerCallContext context)
    {
        lock (Sync)
        {
            if (!Capacities.TryGetValue(request.ResourceId, out int remaining))
                throw new RpcException(
                    new Status(StatusCode.InvalidArgument, "Invalid resource ID."));

            return Task.FromResult(new AvailabilityReply
            {
                ResourceId = request.ResourceId,
                RemainingCapacity = remaining
            });
        }
    }

    public override Task<CapacityReply> ResetData(
        Empty request, ServerCallContext context)
    {
        lock (Sync)
        {
            Capacities = new Dictionary<string, int>(InitialCapacities);
            Reservations.Clear();

            return Task.FromResult(new CapacityReply
            {
                Success = true,
                Message = "All capacities and reservations have been reset."
            });
        }
    }

    private static CapacityReply Failure(string message)
    {
        return new CapacityReply
        {
            Success = false,
            Message = message
        };
    }
}
