# The base images follow a moving tag on purpose: publish.yml rebuilds the
# image every month to pick up their security patches, and a digest would
# freeze them. What must not change (the Photon jar) is checked by sha256.
FROM eclipse-temurin:21-jdk AS builder

# On an upgrade, check that a good import still prints "Database has been
# successfully set up": without that text PhotonLauncher reports a failure
ARG PHOTON_VERSION=1.3.0
# sha256 of the asset published on GitHub Releases (see the release's digest).
# It belongs to PHOTON_VERSION: change both together or the build fails
ARG PHOTON_SHA256=a89707c0045e4807b2a1180e132e68e108d998709f48b6c94b98a6e281f571a5
WORKDIR /build

RUN curl -fsSL --retry 3 -o photon.jar https://github.com/komoot/photon/releases/download/${PHOTON_VERSION}/photon-${PHOTON_VERSION}.jar && \
    echo "${PHOTON_SHA256}  photon.jar" | sha256sum -c -

COPY PhotonLauncher.java .
RUN javac PhotonLauncher.java && \
    jar cfe launcher.jar PhotonLauncher *.class && \
    mkdir photon

# Static wget (busybox) so the distroless image supports healthchecks
FROM busybox:1.37.0-musl AS busybox

###
FROM gcr.io/distroless/java21-debian13

LABEL org.opencontainers.image.source="https://github.com/junisan/mapops" \
      org.opencontainers.image.description="Photon geocoder (OpenSearch) with a launcher that imports from a Nominatim database" \
      org.opencontainers.image.licenses="GPL-3.0"

USER nonroot
WORKDIR /app

COPY --from=busybox /bin/busybox /usr/bin/wget
# Mode 644: compose runs the container under other uids too
COPY --from=builder --chmod=644 /build/photon.jar /app/photon.jar
COPY --from=builder --chmod=644 /build/launcher.jar /app/launcher.jar
COPY --from=builder --chown=nonroot:nonroot /build/photon /photon

# DB_PASSWORD always comes from the env_file (no default baked into the image)
ENV DB_HOST=nominatim \
    DB_PORT=5432 \
    DB_NAME=nominatim \
    DB_USER=nominatim \
    PHOTON_LANGUAGES=de,en,fr,es

# The launcher only waits for Photon: a tiny heap is plenty
ENTRYPOINT ["java", "-Xmx32m", "-XX:+UseSerialGC", "-jar", "/app/launcher.jar"]
