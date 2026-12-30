FROM ubuntu:24.04
ARG ORCA_VERSION=2.5.5
ARG TARGETARCH
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg git python3 python3-pip python3-venv curl ca-certificates xvfb xauth \
    libgl1 libglu1-mesa libgtk-3-0 libwebkit2gtk-4.1-0 libfuse2 libegl1 \
    libosmesa6 libgstreamer-plugins-base1.0-0 libsecret-1-0 \
    && rm -rf /var/lib/apt/lists/*

# Extract the AppImage so no FUSE is needed at runtime.
RUN set -e; \
    case "${TARGETARCH:-amd64}" in \
      arm64) A="_aarch64"; B="_aarch64" ;; \
      *) A=""; B="" ;; \
    esac; \
    curl -fsSL -o /tmp/orca.AppImage \
      "https://github.com/SoftFever/OrcaSlicer/releases/download/v${ORCA_VERSION}/OrcaSlicer_Linux_AppImage_Ubuntu2404${A}_V${ORCA_VERSION}.AppImage"; \
    chmod +x /tmp/orca.AppImage; cd /opt; /tmp/orca.AppImage --appimage-extract >/dev/null; \
    mv squashfs-root orca; rm /tmp/orca.AppImage

# The AppImage ships profiles in a packed format; fetch the plain JSON ones from the same release tag.
RUN git clone -q --depth 1 --branch "v${ORCA_VERSION}" --filter=blob:none --sparse \
      https://github.com/SoftFever/OrcaSlicer.git /tmp/orca-src \
    && git -C /tmp/orca-src sparse-checkout set resources/profiles/BBL \
    && mkdir -p /opt/profiles && mv /tmp/orca-src/resources/profiles/BBL /opt/profiles/BBL \
    && rm -rf /tmp/orca-src

WORKDIR /srv
COPY requirements.txt .
RUN python3 -m venv /venv && /venv/bin/pip install --no-cache-dir -r requirements.txt
COPY app ./app
ENV PATH=/venv/bin:$PATH \
    ORCA_BIN=/opt/orca/AppRun \
    ORCA_PROFILES=/opt/profiles \
    DATA_DIR=/data
VOLUME /data
EXPOSE 8787
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8787"]
