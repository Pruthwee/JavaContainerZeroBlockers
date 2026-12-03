# Build stage: Maven on Java 8 (Spring Boot 2.7.18, single module, JAR)
FROM maven:3.8.6-openjdk-8-slim AS build
WORKDIR /build

# Resolve dependencies first so this layer is cached until pom.xml changes
COPY pom.xml .
RUN mvn -B dependency:go-offline

COPY src ./src
RUN mvn -B clean package -DskipTests

# Runtime stage
FROM amazoncorretto:8
WORKDIR /app

ENV JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0" \
    TZ=UTC \
    APP_PORT=8080 \
    REPORT_PATH=/app/reports \
    BACKUP_PATH=/app/backups

# Non-root user, with the directories the application writes to
RUN groupadd -r -g 1001 app && useradd -r -u 1001 -g app app \
    && mkdir -p /app/reports /app/backups \
    && chown -R app:app /app

COPY --from=build --chown=app:app /build/target/*.jar /app/app.jar

USER app

EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
