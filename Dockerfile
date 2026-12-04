# Build stage: Maven with JDK 8 (project targets Java 1.8, Spring Boot 2.7.18)
FROM maven:3.8.6-openjdk-8-slim AS build
WORKDIR /build

# Resolve dependencies first so this layer is cached until pom.xml changes
COPY pom.xml .
RUN mvn dependency:go-offline -B

COPY src ./src
RUN mvn clean package -DskipTests -B

# Runtime stage
FROM amazoncorretto:8
WORKDIR /app

ENV TZ=UTC \
    APP_PORT=8080 \
    REPORT_PATH=/app/reports \
    BACKUP_PATH=/app/backups \
    JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0"

RUN groupadd -r spring && useradd -r -g spring -d /app spring \
    && mkdir -p /app/reports /app/backups \
    && chown -R spring:spring /app

COPY --from=build --chown=spring:spring /build/target/*.jar /app/app.jar

USER spring

EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -Djava.security.egd=file:/dev/./urandom -jar /app/app.jar"]
