using ServiceA.Models;

namespace SCM_4223.Tests;

public class RentalTransactionTests
{
    [Theory]
    [InlineData(2, 3, 6)]
    [InlineData(1, 1, 1)]
    [InlineData(5, 4, 20)]
    [InlineData(10, 2, 20)]
    public void Credits_ShouldEqualQuantityTimesDays(
        int quantity,
        int days,
        int expectedCredits)
    {
        var transaction = new RentalTransaction
        {
            Quantity = quantity,
            Days = days
        };

        Assert.Equal(expectedCredits, transaction.Credits);
    }
}