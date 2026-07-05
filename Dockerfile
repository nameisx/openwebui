# ============================================================================
#  Open WebUI on Hugging Face Spaces — stock UI, private-bucket persistence
#  - Base image is untouched Open WebUI (exact same look & features)
#  - Litestream streams webui.db (logins + chats) to your private S3 bucket
#  - File uploads go to the same bucket via Open WebUI's native S3 storage
# ============================================================================

# Pin a release tag (e.g. v0.6.x) for reproducible builds, or keep "main"
# and use HF "Factory rebuild" to pull the latest Open WebUI when updating.
ARG OPENWEBUI_TAG=main
FROM ghcr.io/open-webui/open-webui:${OPENWEBUI_TAG}

USER root

# ---- Litestream (SQLite -> S3 streaming replication) ----------------------
ARG LITESTREAM_VERSION=0.3.13
ADD https://github.com/benbjohnson/litestream/releases/download/v${LITESTREAM_VERSION}/litestream-v${LITESTREAM_VERSION}-linux-amd64.tar.gz /tmp/litestream.tar.gz
RUN tar -C /usr/local/bin -xzf /tmp/litestream.tar.gz litestream \
 && rm /tmp/litestream.tar.gz \
 && chmod 755 /usr/local/bin/litestream

# ---- Space entrypoint (restore -> replicate -> run Open WebUI) ------------
COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh

# ---- Permissions: HF Spaces runs containers as non-root UID 1000 ----------
RUN mkdir -p /app/backend/data \
 && chown -R 1000:1000 /app/backend/data \
 && chmod -R 777 /app/backend/data

ENV HOME=/app/backend/data \
    DATA_DIR=/app/backend/data \
    HOST=0.0.0.0 \
    PORT=8080 \
    STORAGE_PROVIDER=s3

USER 1000
WORKDIR /app/backend
EXPOSE 8080

CMD ["/entrypoint.sh"]
