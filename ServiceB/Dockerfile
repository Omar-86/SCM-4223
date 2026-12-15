
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS base
WORKDIR /app

EXPOSE 5228
ENV ASPNETCORE_URLS=http://+:5228
ENV ASPNETCORE_Kestrel__EndpointDefaults__Protocols=Http2

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

COPY ["Directory.Packages.props", "./"]
COPY ["ServiceB/ServiceB.csproj", "ServiceB/"]

RUN dotnet restore "ServiceB/ServiceB.csproj"

COPY ServiceB/ ServiceB/

WORKDIR /src/ServiceB

RUN dotnet publish "ServiceB.csproj" -c Release -o /app/publish /p:UseAppHost=false

FROM base AS final
WORKDIR /app

COPY --from=build /app/publish .

ENTRYPOINT ["dotnet", "ServiceB.dll"]
