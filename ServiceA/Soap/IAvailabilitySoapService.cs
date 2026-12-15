
using CoreWCF;
using System.Runtime.Serialization;

namespace ServiceA.Soap;

[ServiceContract]
public interface IAvailabilitySoapService
{
    [OperationContract]
    Task<AvailabilitySoapResponse> GetAvailability(string resourceId);
}

[DataContract]
public class AvailabilitySoapResponse
{
    [DataMember]
    public string ResourceId { get; set; } = string.Empty;

    [DataMember]
    public int RemainingCapacity { get; set; }
}
