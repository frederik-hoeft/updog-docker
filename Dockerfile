FROM python:3.13-slim

# Pin the upstream release. Bump deliberately; the wrapper script does not
# depend on a specific updog version beyond its CLI flags.
ARG UPDOG_VERSION=2.0.1

LABEL org.opencontainers.image.title="updog-docker" \
      org.opencontainers.image.description="Unofficial Docker image for updog. Not affiliated with or endorsed by sc0tfree." \
      org.opencontainers.image.source="https://github.com/frederik-hoeft/updog-docker" \
      org.opencontainers.image.url="https://github.com/frederik-hoeft/updog-docker" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="${UPDOG_VERSION}"

RUN pip install --no-cache-dir "updog==${UPDOG_VERSION}" \
    && updog --version

# Empty cwd so a raw `docker run` without -d does not serve the image root.
# Unbuffered so the "Serving ..." line shows up when stdout is not a TTY.
WORKDIR /tmp
ENV PYTHONUNBUFFERED=1

EXPOSE 9090

CMD ["updog"]
