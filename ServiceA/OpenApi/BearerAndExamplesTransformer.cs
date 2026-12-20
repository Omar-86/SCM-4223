using System.Text.Json.Nodes;
using Microsoft.AspNetCore.OpenApi;
using Microsoft.OpenApi;

namespace ServiceA.OpenApi;

public sealed class BearerAndExamplesTransformer : IOpenApiDocumentTransformer
{
    public Task TransformAsync(
        OpenApiDocument document,
        OpenApiDocumentTransformerContext context,
        CancellationToken cancellationToken)
    {
        document.Components ??= new OpenApiComponents();
        document.Components.SecuritySchemes ??=
            new Dictionary<string, IOpenApiSecurityScheme>();

        document.Components.SecuritySchemes["Bearer"] = new OpenApiSecurityScheme
        {
            Type = SecuritySchemeType.Http,
            Scheme = "bearer",
            BearerFormat = "JWT",
            Description = "Enter only the JWT access token returned by POST /auth/token. Do not include the Bearer prefix."
        };

        ImproveRequestAndResponseSchemas(document);

        foreach (var (path, pathItem) in document.Paths)
        {
            if (pathItem.Operations is null)
                continue;

            foreach (var (method, operation) in pathItem.Operations)
            {
                if (IsProtectedPath(path))
                {
                    operation.Security ??= new List<OpenApiSecurityRequirement>();
                    operation.Security.Add(new OpenApiSecurityRequirement
                    {
                        [new OpenApiSecuritySchemeReference("Bearer", null)] = []
                    });
                }

                AddExamples(path, method, operation);
            }
        }

        return Task.CompletedTask;
    }

    private static bool IsProtectedPath(string path) =>
        path is "/transactions" or
            "/transactions/{id}" or
            "/availability/{resourceId}" or
            "/admin/reset" or
            "/ws";

    private static void AddExamples(
        string path,
        HttpMethod method,
        OpenApiOperation operation)
    {
        if (path == "/auth/token" && method == HttpMethod.Post)
        {
            SetResponses(operation,
                ("200", "Access token issued.", new { accessToken = "<jwt>", tokenType = "Bearer", expiresIn = 1800 }),
                ("401", "Invalid username or password.", new { title = "Unauthorized", status = 401 }));
            SetRequest(operation, new { username = "admin", password = "<dummy-password>" });
            return;
        }

        if (path == "/transactions" && method == HttpMethod.Post)
        {
            SetResponses(operation,
                ("201", "Transaction created and credits reserved.", new { id = 1, resourceId = "4223-R1", quantity = 2, days = 3, credits = 6 }),
                ("400", "Rental days or quantity are invalid.", new { error = "Rental days must be between 1 and 4." }),
                ("409", "Insufficient capacity.", new { error = "Insufficient capacity." }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            SetRequest(operation, new { resourceId = "4223-R1", quantity = 2, days = 3 });
            return;
        }

        if (path == "/transactions" && method == HttpMethod.Get)
        {
            SetResponses(operation,
                ("200", "Transactions returned.", new[] { new { id = 1, resourceId = "4223-R1", quantity = 2, days = 3, credits = 6 } }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            return;
        }

        if (path == "/transactions/{id}" && method == HttpMethod.Get)
        {
            SetResponses(operation,
                ("200", "Transaction returned.", new { id = 1, resourceId = "4223-R1", quantity = 2, days = 3, credits = 6 }),
                ("404", "Transaction not found.", new { error = "Transaction not found." }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            return;
        }

        if (path == "/transactions/{id}" && method == HttpMethod.Put)
        {
            SetResponses(operation,
                ("200", "Transaction updated.", new { id = 1, resourceId = "4223-R1", quantity = 3, days = 3, credits = 9 }),
                ("400", "Update is invalid.", new { error = "Rental days must be between 1 and 4." }),
                ("403", "User role cannot update transactions.", new { title = "Forbidden", status = 403 }),
                ("404", "Transaction not found.", new { error = "Transaction not found." }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            SetRequest(operation, new { resourceId = "4223-R1", quantity = 3, days = 3 });
            return;
        }

        if (path == "/transactions/{id}" && method == HttpMethod.Delete)
        {
            SetResponses(operation,
                ("204", "Transaction cancelled.", null),
                ("403", "User role cannot delete transactions.", new { title = "Forbidden", status = 403 }),
                ("404", "Transaction not found.", new { error = "Transaction not found." }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            return;
        }

        if (path == "/availability/{resourceId}" && method == HttpMethod.Get)
        {
            SetResponses(operation,
                ("200", "Availability returned.", new { resourceId = "4223-R1", remainingCapacity = 4243 }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }));
            return;
        }

        if (path == "/admin/reset" && method == HttpMethod.Post)
        {
            SetResponses(operation,
                ("200", "System reset.", new
                {
                    message = "System reset successfully.",
                    capacities = new { R1 = 4243, R2 = 4248, R3 = 4253 },
                    transactionsCount = 0,
                    nextTransactionId = 1
                }),
                ("401", "Authentication is required.", new { title = "Unauthorized", status = 401 }),
                ("403", "User role cannot reset the system.", new { title = "Forbidden", status = 403 }));
        }
    }

    private static void SetRequest(OpenApiOperation operation, object value)
    {
        var node = JsonNode.Parse(System.Text.Json.JsonSerializer.Serialize(value));
        operation.RequestBody ??= new OpenApiRequestBody();
        operation.RequestBody.Description = "JSON request body.";

        if (operation.RequestBody.Content is not null &&
            operation.RequestBody.Content.TryGetValue("application/json", out var mediaType))
        {
            mediaType.Examples = new Dictionary<string, IOpenApiExample>
            {
                ["example"] = new OpenApiExample { Value = node }
            };
        }
    }

    private static void ImproveRequestAndResponseSchemas(OpenApiDocument document)
    {
        document.Components ??= new OpenApiComponents();
        document.Components.Schemas ??= new Dictionary<string, IOpenApiSchema>();

        if (document.Components.Schemas.TryGetValue("RentalTransaction", out var schema) &&
            schema is OpenApiSchema rentalSchema)
        {
            rentalSchema.Required = new HashSet<string>
            {
                "resourceId",
                "quantity",
                "days"
            };

            if (rentalSchema.Properties is not null)
            {
                if (rentalSchema.Properties.TryGetValue("id", out var idSchema) && idSchema is OpenApiSchema id)
                    id.ReadOnly = true;

                if (rentalSchema.Properties.TryGetValue("credits", out var creditsSchema) && creditsSchema is OpenApiSchema credits)
                    credits.ReadOnly = true;

                if (rentalSchema.Properties.TryGetValue("quantity", out var quantitySchema) && quantitySchema is OpenApiSchema quantity)
                    quantity.Minimum = "1";

                if (rentalSchema.Properties.TryGetValue("days", out var daysSchema) && daysSchema is OpenApiSchema days)
                {
                    days.Minimum = "1";
                    days.Maximum = "4";
                }
            }
        }
    }

    private static void SetResponses(
        OpenApiOperation operation,
        params (string Status, string Description, object? Example)[] responses)
    {
        operation.Responses ??= new OpenApiResponses();

        foreach (var response in responses)
        {
            var openApiResponse = new OpenApiResponse
            {
                Description = response.Description
            };

            if (response.Example is not null)
            {
                var node = JsonNode.Parse(System.Text.Json.JsonSerializer.Serialize(response.Example));
                openApiResponse.Content = new Dictionary<string, OpenApiMediaType>
                {
                    ["application/json"] = new OpenApiMediaType
                    {
                        Examples = new Dictionary<string, IOpenApiExample>
                        {
                            ["example"] = new OpenApiExample { Value = node }
                        }
                    }
                };
            }

            operation.Responses[response.Status] = openApiResponse;
        }
    }
}
