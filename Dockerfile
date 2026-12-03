# syntax=docker/dockerfile:1

# Build stage: compile and package the Spring Boot application with Maven on Java 8
FROM maven:3.8.6-openjdk-8-slim AS build

WORKDIR /build

# Copy the Maven pom first and resolve dependencies (layer caching)
COPY pom.xml .
RUN mvn dependency:go-offline -B

# Copy the application source and build the jar
COPY src ./src
RUN mvn clean package -DskipTests -B

# Runtime stage: run the application on the job's base image
FROM amazoncorretto:8

# Metadata
LABEL maintainer="ResortsLite Team" \
      description="Legacy resort booking demo - Java 8 / Spring Boot 2.7.x" \
      org.opencontainers.image.title="resortslite" \
      org.opencontainers.image.description="ResortsLite resort booking application" \
      org.opencontainers.image.version="1.0.0" \
      org.opencontainers.image.source="https://github.com/demo/resortslite" \
      org.opencontainers.image.licenses="Proprietary"

# Timezone
ENV TZ=UTC

# JVM options tuned for a container environment
ENV JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0"

# Create a non-root user and a writable home directory
RUN groupadd -r appgroup && useradd -r -g appgroup -d /app -s /sbin/nologin appuser

# Copy the built jar from the build stage
COPY --from=build /build/target/*.jar /app/resortslite.jar

# Make the jar readable by the non-root user
RUN chown -R appuser:appgroup /app && chmod 644 /app/resortslite.jar

# Expose the application port (server.port from application.properties)
EXPOSE 8080

# Switch to the non-root user
USER appuser

WORKDIR /app

# Run the application
ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar /app/resortslite.jar"]
