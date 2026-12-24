# Base image from Red Hat Container Catalog (UBI 9 Minimal).
# Pinned to minor tag + immutable multi-arch manifest digest.
# Intentionally pinned to 9.8 (while 9.9 is available) so GitHub Dependabot
# immediately detects an update when testing.
FROM registry.access.redhat.com/ubi9/ubi-minimal:9.9@sha256:66d1fdeeb28ccb47a769750494fddba2b23ddbca7dc3958f67ede3ff1d501b3d

ARG APP_VERSION="1.0.0"
ARG BUILD_DATE="unknown"
ARG VCS_REF="unknown"

# Red Hat Container Catalog & OpenShift recommended labels + OCI standard labels
LABEL name="dependabot-bash-demo" \
      vendor="Personal Lab" \
      version="${APP_VERSION}" \
      release="1" \
      summary="Simple OpenShift-ready Bash application for testing GitHub Dependabot" \
      description="Minimal Bash service packaged on Red Hat UBI 9 Minimal following OpenShift restricted-v2 SCC best practices." \
      io.k8s.display-name="Dependabot Bash Demo" \
      io.k8s.description="Minimal Bash service packaged on Red Hat UBI 9 Minimal for OpenShift." \
      io.openshift.tags="bash,ubi9,openshift,dependabot" \
      org.opencontainers.image.title="dependabot-bash-demo" \
      org.opencontainers.image.description="Minimal Bash service packaged on Red Hat UBI 9 Minimal for OpenShift." \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.revision="${VCS_REF}"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Apply latest UBI security patches without docs or weak dependencies and clean package caches
RUN microdnf upgrade -y --nodocs --setopt=install_weak_deps=0 \
    && microdnf clean all \
    && rm -rf /var/cache/yum /var/cache/dnf /tmp/*

# Prepare application directory following OpenShift arbitrary-UID / GID-0 conventions
ENV APP_HOME="/opt/app" \
    APP_NAME="dependabot-bash-demo" \
    LOG_LEVEL="INFO" \
    INTERVAL_SECONDS="30" \
    HEALTH_FILE="/tmp/app.healthy" \
    HOME="/tmp"

WORKDIR "${APP_HOME}"

COPY --chown=1001:0 src/app.sh "${APP_HOME}/app.sh"

# Ensure executable permissions and that group 0 (root group) has identical permissions
# to owner so any arbitrary OpenShift UID (restricted-v2 SCC) can execute and read app files.
RUN chmod 0755 "${APP_HOME}/app.sh" \
    && chgrp -R 0 "${APP_HOME}" \
    && chmod -R g=u "${APP_HOME}"

# Use numeric non-root UID so Kubernetes/OpenShift runAsNonRoot admission succeeds
USER 1001

STOPSIGNAL SIGTERM

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD ["/opt/app/app.sh", "--healthcheck"]

ENTRYPOINT ["/opt/app/app.sh"]
