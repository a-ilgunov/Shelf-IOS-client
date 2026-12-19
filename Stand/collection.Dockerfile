# Collection Service with its EF Core schema as an idempotent SQL script (/app/migrate.sql): the service
# does not migrate the database itself, so ./start.sh applies the script.
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY CollectionService.csproj ./
RUN dotnet restore CollectionService.csproj
COPY . .
RUN dotnet publish CollectionService.csproj -c Release -o /app/publish /p:UseAppHost=false
RUN dotnet tool install --global dotnet-ef --version "10.*" \
 && /root/.dotnet/tools/dotnet-ef migrations script --idempotent --no-build -o /app/publish/migrate.sql \
    || /root/.dotnet/tools/dotnet-ef migrations script --idempotent -o /app/publish/migrate.sql

FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
ENV ASPNETCORE_HTTP_PORTS=8080
COPY --from=build /app/publish .
ENTRYPOINT ["dotnet", "CollectionService.dll"]
