
namespace ServiceA.Models;

public class RentalTransaction
{
    public int Id { get; set; }

    public string ResourceId { get; set; } = string.Empty;

    public int Quantity { get; set; }

    public int Days { get; set; }

    public int Credits => Quantity * Days;
}
