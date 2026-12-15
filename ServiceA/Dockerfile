
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS base
WORKDIR /app

EXPOSE 5126
ENV ASPNETCORE_URLS=http://+:5126

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

COPY ["Directory.Packages.props", "./"]
COPY ["ServiceA/ServiceA.csproj", "ServiceA/"]

RUN dotnet restore "ServiceA/ServiceA.csproj"

COPY ServiceA/ ServiceA/

WORKDIR /src/ServiceA

RUN dotnet publish "ServiceA.csproj" -c Release -o /app/publish /p:UseAppHost=false

FROM base AS final
WORKDIR /app

COPY --from=build /app/publish .

ENTRYPOINT ["dotnet", "ServiceA.dll"]
