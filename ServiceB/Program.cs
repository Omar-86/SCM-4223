
using ServiceB.Services;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddGrpc();

var app = builder.Build();

app.MapGrpcService<CapacityServiceImpl>();

app.MapGet("/", () =>
    "Capacity Service is Running!");

app.Run();
