using CoreWCF;
using Grpc.Core;
using ServiceA.Services;

namespace ServiceA.Soap;

public class AvailabilitySoapService : IAvailabilitySoapService
{
    private readonly CapacityGrpcClient _client;

    public AvailabilitySoapService(CapacityGrpcClient client)
    {
        _client = client;
    }

    public async Task<AvailabilitySoapResponse> GetAvailability(
        string resourceId)
    {
        if (resourceId != "4223-R1" &&
            resourceId != "4223-R2" &&
            resourceId != "4223-R3")
        {
            throw new FaultException<AvailabilitySoapFault>(
                new AvailabilitySoapFault
                {
                    Message = "Invalid Resource ID."
                },
                "Invalid Resource ID.");
        }

        try
        {
            int remaining = await _client.GetAvailability(resourceId);

            return new AvailabilitySoapResponse
            {
                ResourceId = resourceId,
                RemainingCapacity = remaining
            };
        }
        catch (RpcException)
        {
            throw new FaultException<AvailabilitySoapFault>(
                new AvailabilitySoapFault
                {
                    Message = "Capacity Service is unavailable."
                },
                "Capacity Service is unavailable.");
        }
    }
}
