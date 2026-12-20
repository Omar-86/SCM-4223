
using System.Collections.Concurrent;
using ServiceA.Services;
using ServiceA.Models;
using ServiceA.Soap;
using ServiceA.Auth;
using Grpc.Core;
using CoreWCF;
using CoreWCF.Configuration;
using CoreWCF.Channels;
using CoreWCF.Description;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.IdentityModel.Tokens;

var builder = WebApplication.CreateBuilder(args);

// JWT configuration
var jwtSecret = builder.Configuration["Jwt:Secret"]
    ?? throw new InvalidOperationException("JWT Secret is missing.");

var jwtIssuer = builder.Configuration["Jwt:Issuer"]
    ?? throw new InvalidOperationException("JWT Issuer is missing.");

var jwtAudience = builder.Configuration["Jwt:Audience"]
    ?? throw new InvalidOperationException("JWT Audience is missing.");

var signingKey = new SymmetricSecurityKey(
    Convert.FromBase64String(jwtSecret));

builder.Services
    .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = signingKey,

            ValidateIssuer = true,
            ValidIssuer = jwtIssuer,

            ValidateAudience = true,
            ValidAudience = jwtAudience,

            ValidateLifetime = true,
            ClockSkew = TimeSpan.FromSeconds(30),

            RoleClaimType = System.Security.Claims.ClaimTypes.Role
        };
    });

builder.Services.AddAuthorization();
builder.Services.AddSingleton<TokenService>();

// gRPC client and WebSocket manager
builder.Services.AddSingleton<CapacityGrpcClient>();
builder.Services.AddSingleton<WebSocketConnectionManager>();

// SOAP services
builder.Services.AddServiceModelServices();
builder.Services.AddServiceModelMetadata();

builder.Services.AddSingleton<IServiceBehavior,
    UseRequestHeadersForMetadataAddressBehavior>();

builder.Services.AddTransient<AvailabilitySoapService>();

// OpenAPI
builder.Services.AddOpenApi("v1", options =>
{
    options.AddDocumentTransformer<ServiceA.OpenApi.BearerAndExamplesTransformer>();
});

var app = builder.Build();

var webSocketManager =
    app.Services.GetRequiredService<WebSocketConnectionManager>();

// Middleware
app.UseWebSockets();
app.UseAuthentication();
app.UseAuthorization();

// SOAP WSDL metadata
var metadata = app.Services
    .GetRequiredService<ServiceMetadataBehavior>();

metadata.HttpGetEnabled = true;

// SOAP 1.1 endpoint
app.UseServiceModel(serviceBuilder =>
{
    serviceBuilder
        .AddService<AvailabilitySoapService>()
        .AddServiceEndpoint<AvailabilitySoapService,
            IAvailabilitySoapService>(
                new BasicHttpBinding(),
                "/AvailabilityService.svc");
});

// Keep the machine-readable API contract available in local and container runs.
app.MapOpenApi();

app.UseSwaggerUI(options =>
{
    options.RoutePrefix = "swagger";
    options.SwaggerEndpoint("/openapi/v1.json", "SCM-4223 API v1");
    options.DocumentTitle = "SCM-4223 API";
    options.ConfigObject.PersistAuthorization = true;
    options.ConfigObject.DeepLinking = true;
    options.UseRequestInterceptor("(req) => { const authorized = window.ui && window.ui.authSelectors && window.ui.authSelectors.authorized(); const plainAuth = authorized && typeof authorized.toJS === 'function' ? authorized.toJS() : authorized; const bearer = plainAuth && (plainAuth.Bearer || (typeof authorized.get === 'function' && authorized.get('Bearer'))); if (bearer && bearer.value) { req.headers = req.headers || {}; req.headers.Authorization = 'Bearer ' + String(bearer.value).replace(/^Bearer\\s+/i, ''); } return req; }");
});

app.MapGet("/health/live", () => Results.Ok(new { status = "live" }))
    .AllowAnonymous();

app.MapGet("/health/ready", async (CapacityGrpcClient client) =>
{
    try
    {
        await client.GetAvailability("4223-R1");
        return Results.Ok(new { status = "ready" });
    }
    catch (RpcException)
    {
        return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
    }
})
.AllowAnonymous();

// Token generation endpoint
app.MapPost("/auth/token", (
    LoginRequest request,
    IConfiguration configuration,
    TokenService tokenService) =>
{
    var adminUsername = configuration["Admin:Username"];
    var adminPassword = configuration["Admin:Password"];

    var userUsername = configuration["User:Username"];
    var userPassword = configuration["User:Password"];

    if (request.Username == adminUsername &&
        request.Password == adminPassword)
    {
        return Results.Ok(new
        {
            accessToken = tokenService.CreateToken(
                request.Username, "Admin"),
            tokenType = "Bearer",
            expiresIn = 1800
        });
    }

    if (request.Username == userUsername &&
        request.Password == userPassword)
    {
        return Results.Ok(new
        {
            accessToken = tokenService.CreateToken(
                request.Username, "User"),
            tokenType = "Bearer",
            expiresIn = 1800
        });
    }

    return Results.Unauthorized();
})
.WithSummary("Create an access token")
.WithDescription("Exchange a configured Admin or User account for a signed JWT. Send it as a Bearer token to protected endpoints.")
.Produces(200)
.Produces(401)
.AllowAnonymous();

// In-memory transaction storage
var transactions = new ConcurrentDictionary<int, RentalTransaction>();
var nextId = 0;

// GET all transactions
app.MapGet("/transactions", () =>
    Results.Ok(transactions.Values))
    .WithSummary("List rental transactions")
.Produces<RentalTransaction[]>(200)
.Produces(401)
    .RequireAuthorization();

// GET transaction by ID
app.MapGet("/transactions/{id:int}", IResult (int id) =>
{
    if (!transactions.TryGetValue(id, out var transaction))
        return Results.NotFound("Transaction not found.");

    return Results.Ok(transaction);
})
 .WithSummary("Get a rental transaction")
.Produces<RentalTransaction>(200)
.Produces(401)
.ProducesProblem(404)
.RequireAuthorization();

// POST transaction
app.MapPost("/transactions", async (
    RentalTransaction request,
    CapacityGrpcClient client) =>
{
    if (string.IsNullOrWhiteSpace(request.ResourceId) ||
        (request.ResourceId != "4223-R1" &&
        request.ResourceId != "4223-R2" &&
        request.ResourceId != "4223-R3"))
        return Results.BadRequest("Invalid Resource ID.");

    if (request.Quantity <= 0)
        return Results.BadRequest("Quantity must be greater than zero.");

    if (request.Days < 1 || request.Days > 4)
        return Results.BadRequest("Rental days must be between 1 and 4.");

    if (request.Quantity > int.MaxValue / request.Days)
        return Results.BadRequest("Quantity multiplied by days is too large.");

    int credits = request.Quantity * request.Days;
    int transactionId = Interlocked.Increment(ref nextId);
    int remainingCapacity;

    try
    {
        var response = await client.ReserveCapacity(
            transactionId, request.ResourceId, credits);

        if (!response.Success)
            return Results.Conflict(response.Message);

        remainingCapacity = response.RemainingCapacity;
    }
    catch (RpcException)
    {
        return Results.StatusCode(503);
    }

    var transaction = new RentalTransaction
    {
        Id = transactionId,
        ResourceId = request.ResourceId,
        Quantity = request.Quantity,
        Days = request.Days
    };

    if (!transactions.TryAdd(transaction.Id, transaction))
    {
        await client.ReleaseCapacity(transaction.Id);
        return Results.Problem("Could not store the transaction.");
    }

    await webSocketManager.NotifyAsync(
        transaction.Id,
        transaction.ResourceId,
        "created",
        remainingCapacity);

    return Results.Created(
        $"/transactions/{transaction.Id}", transaction);
})
 .WithSummary("Create a rental transaction and reserve credits")
.Produces<RentalTransaction>(201)
.Produces(400)
.Produces(409)
.Produces(401)
.RequireAuthorization();

// PUT transaction: Admin only
app.MapPut("/transactions/{id:int}", async (
    int id,
    RentalTransaction request,
    CapacityGrpcClient client) =>
{
    if (!transactions.TryGetValue(id, out var transaction))
        return Results.NotFound("Transaction not found.");

    if (request.ResourceId != transaction.ResourceId)
        return Results.BadRequest(
            "Changing Resource ID is not supported.");

    if (request.Quantity <= 0)
        return Results.BadRequest("Quantity must be greater than zero.");

    if (request.Days < 1 || request.Days > 4)
        return Results.BadRequest("Rental days must be between 1 and 4.");

    if (request.Quantity > int.MaxValue / request.Days)
        return Results.BadRequest("Quantity multiplied by days is too large.");

    int newCredits = request.Quantity * request.Days;
    int remainingCapacity;

    try
    {
        var response = await client.AdjustCapacity(id, newCredits);

        if (!response.Success)
            return Results.Conflict(response.Message);

        remainingCapacity = response.RemainingCapacity;
    }
    catch (RpcException)
    {
        return Results.StatusCode(503);
    }

    transaction.Quantity = request.Quantity;
    transaction.Days = request.Days;

    await webSocketManager.NotifyAsync(
        transaction.Id,
        transaction.ResourceId,
        "updated",
        remainingCapacity);

    return Results.Ok(transaction);
})
 .WithSummary("Update a rental transaction (Admin only)")
.Produces<RentalTransaction>(200)
.Produces(400)
.Produces(401)
.Produces(403)
.ProducesProblem(404)
.RequireAuthorization(policy => policy.RequireRole("Admin"));

// DELETE transaction: Admin only
app.MapDelete("/transactions/{id:int}", async (
    int id,
    CapacityGrpcClient client) =>
{
    if (!transactions.TryGetValue(id, out var transaction))
        return Results.NotFound("Transaction not found.");

    int remainingCapacity;

    try
    {
        var response = await client.ReleaseCapacity(id);

        if (!response.Success)
            return Results.Conflict(response.Message);

        remainingCapacity = response.RemainingCapacity;
    }
    catch (RpcException)
    {
        return Results.StatusCode(503);
    }

    transactions.TryRemove(id, out _);

    await webSocketManager.NotifyAsync(
        transaction.Id,
        transaction.ResourceId,
        "cancelled",
        remainingCapacity);

    return Results.NoContent();
})
 .WithSummary("Cancel a rental transaction and release credits (Admin only)")
.Produces(204)
.Produces(401)
.Produces(403)
.ProducesProblem(404)
.RequireAuthorization(policy => policy.RequireRole("Admin"));

// WebSocket endpoint: valid JWT required
app.MapGet("/ws", async (
    HttpContext context,
    WebSocketConnectionManager manager,
    CapacityGrpcClient client) =>
{
    if (!context.WebSockets.IsWebSocketRequest)
    {
        context.Response.StatusCode = 400;
        return;
    }

    using var socket =
        await context.WebSockets.AcceptWebSocketAsync();

    await manager.HandleClientAsync(
        socket,
        client,
        context.RequestAborted);
})
 .WithSummary("Subscribe to resource capacity events over WebSocket")
.RequireAuthorization();

// Availability endpoint
app.MapGet("/availability/{resourceId}", async (
    string resourceId,
    CapacityGrpcClient client) =>
{
    try
    {
        var remaining = await client.GetAvailability(resourceId);

        return Results.Ok(new
        {
            ResourceId = resourceId,
            RemainingCapacity = remaining
        });
    }
    catch (RpcException)
    {
        return Results.StatusCode(503);
    }
})
 .WithSummary("Read resource availability")
.Produces(200)
.Produces(401)
.RequireAuthorization();

// Admin Reset endpoint
app.MapPost("/admin/reset", async (
    CapacityGrpcClient client) =>
{
    try
    {
        var result = await client.ResetData();

        if (!result.Success)
            return Results.Problem(result.Message);

        transactions.Clear();
        Interlocked.Exchange(ref nextId, 0);

        return Results.Ok(new
        {
            message = "System reset successfully.",
            capacities = new
            {
                R1 = 4243,
                R2 = 4248,
                R3 = 4253
            },
            transactionsCount = transactions.Count,
            nextTransactionId = 1
        });
    }
    catch (RpcException)
    {
        return Results.StatusCode(503);
    }
})
.Produces(200)
.Produces(401)
.Produces(403)
.ProducesProblem(500)
.RequireAuthorization(policy => policy.RequireRole("Admin"));

app.Run();

public record LoginRequest(string Username, string Password);
