# syntax=docker/dockerfile:1
# Community Service has no Dockerfile yet. Gradle is downloaded on the host by start.sh (with resume),
# because downloading it inside the build over a slow network times out and loses progress.
FROM eclipse-temurin:21-jdk AS build
COPY --from=gradle-dist gradle-bin.zip /opt/gradle.zip
RUN cd /opt && jar xf gradle.zip && rm gradle.zip && mv gradle-* gradle && chmod +x gradle/bin/gradle
WORKDIR /src
COPY . .
# Dependencies stay in a cache between attempts, so a dropped connection does not start from scratch.
RUN --mount=type=cache,target=/root/.gradle \
    /opt/gradle/bin/gradle bootJar --no-daemon -x test \
      -Dorg.gradle.internal.http.connectionTimeout=120000 \
      -Dorg.gradle.internal.http.socketTimeout=300000 \
      -Dorg.gradle.internal.repository.max.retries=10 \
    && find build/libs -name '*.jar' ! -name '*-plain.jar' -exec cp {} /app.jar \;

FROM eclipse-temurin:21-jre
COPY --from=build /app.jar /app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "/app.jar"]
