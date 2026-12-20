extern alias ServiceBProto;

using Google.Protobuf.WellKnownTypes;
using Grpc.Core;
using CapacityProto = ServiceBProto::ServiceB;
using CapacityImplementation = ServiceBProto::ServiceB.Services;

namespace SCM_4223.Tests;

public class CapacityServiceTests
{
    private static readonly ServerCallContext Context = null!;

    [Fact]
    public async Task ReserveAdjustAndRelease_UpdateCapacityAndRejectDuplicateRelease()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var reserved = await service.ReserveCapacity(new CapacityProto.ReserveRequest
        {
            TransactionId = 1001,
            ResourceId = "4223-R1",
            Credits = 6
        }, Context);

        Assert.True(reserved.Success);
        Assert.Equal(4237, reserved.RemainingCapacity);

        var adjusted = await service.AdjustCapacity(new CapacityProto.AdjustRequest
        {
            TransactionId = 1001,
            NewCredits = 10
        }, Context);
        Assert.True(adjusted.Success);
        Assert.Equal(4233, adjusted.RemainingCapacity);

        var released = await service.ReleaseCapacity(new CapacityProto.ReleaseRequest
        {
            TransactionId = 1001
        }, Context);
        Assert.True(released.Success);
        Assert.Equal(4243, released.RemainingCapacity);

        var duplicateRelease = await service.ReleaseCapacity(new CapacityProto.ReleaseRequest
        {
            TransactionId = 1001
        }, Context);
        Assert.False(duplicateRelease.Success);

        var final = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R1"
        }, Context);
        Assert.Equal(4243, final.RemainingCapacity);
    }

    [Fact]
    public async Task InsufficientCapacity_DoesNotChangeCapacity()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var rejected = await service.ReserveCapacity(new CapacityProto.ReserveRequest
        {
            TransactionId = 1002,
            ResourceId = "4223-R1",
            Credits = 4244
        }, Context);

        Assert.False(rejected.Success);
        var availability = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R1"
        }, Context);
        Assert.Equal(4243, availability.RemainingCapacity);
    }

    [Fact]
    public async Task UnknownResourceAndZeroCredits_AreRejectedWithoutChangingCapacity()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var unknown = await service.ReserveCapacity(new CapacityProto.ReserveRequest
        {
            TransactionId = 1004,
            ResourceId = "UNKNOWN-R9",
            Credits = 1
        }, Context);
        Assert.False(unknown.Success);

        var zero = await service.ReserveCapacity(new CapacityProto.ReserveRequest
        {
            TransactionId = 1005,
            ResourceId = "4223-R1",
            Credits = 0
        }, Context);
        Assert.False(zero.Success);

        var availability = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R1"
        }, Context);
        Assert.Equal(4243, availability.RemainingCapacity);
    }

    [Fact]
    public async Task AdjustUnknownReservationAndDuplicateRelease_AreRejected()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var adjusted = await service.AdjustCapacity(new CapacityProto.AdjustRequest
        {
            TransactionId = 9999,
            NewCredits = 10
        }, Context);
        Assert.False(adjusted.Success);

        var released = await service.ReleaseCapacity(new CapacityProto.ReleaseRequest
        {
            TransactionId = 9999
        }, Context);
        Assert.False(released.Success);

        var availability = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R1"
        }, Context);
        Assert.Equal(4243, availability.RemainingCapacity);
    }

    [Fact]
    public async Task ExactCapacityAndAdjustmentToZeroCredits_AreHandled()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var exact = await service.ReserveCapacity(new CapacityProto.ReserveRequest
        {
            TransactionId = 1006,
            ResourceId = "4223-R1",
            Credits = 4243
        }, Context);
        Assert.True(exact.Success);
        Assert.Equal(0, exact.RemainingCapacity);

        var rejectedAdjust = await service.AdjustCapacity(new CapacityProto.AdjustRequest
        {
            TransactionId = 1006,
            NewCredits = 0
        }, Context);
        Assert.False(rejectedAdjust.Success);

        var availability = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R1"
        }, Context);
        Assert.Equal(0, availability.RemainingCapacity);
    }

    [Fact]
    public async Task DuplicateReservation_IsRejectedWithoutChangingCapacity()
    {
        var service = new CapacityImplementation.CapacityServiceImpl();
        await service.ResetData(new Empty(), Context);

        var request = new CapacityProto.ReserveRequest
        {
            TransactionId = 1003,
            ResourceId = "4223-R2",
            Credits = 5
        };
        Assert.True((await service.ReserveCapacity(request, Context)).Success);

        var duplicate = await service.ReserveCapacity(request, Context);
        Assert.False(duplicate.Success);
        var availability = await service.GetAvailability(new CapacityProto.AvailabilityRequest
        {
            ResourceId = "4223-R2"
        }, Context);
        Assert.Equal(4243, availability.RemainingCapacity);
    }
}
