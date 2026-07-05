# ============================================================================
#  Open WebUI on Hugging Face Spaces — stock UI, persistence in an
#  HF Storage Bucket (hf://buckets/johnwick3690/openwebui)
#
#  HF Buckets have no S3 API, so instead of Litestream we use:
#   - a platform volume mount of the bucket (preferred, zero secrets), OR
#   - the official `hf` CLI (isolated venv) with an HF_TOKEN secret
#  The entrypoint auto-detects whichever one is available.
# ============================================================================

ARG OPENWEBUI_TAG=main
FROM ghcr.io/open-webui/open-webui:${OPENWEBUI_TAG}

USER root

# ---- hf CLI in its own venv (never touches Open WebUI's dependencies) -----
RUN python3 -m venv /opt/hfcli \
 && /opt/hfcli/bin/pip install --no-cache-dir "huggingface_hub[cli]>=1.5.0" hf_xet \
 && ln -sf /opt/hfcli/bin/hf /usr/local/bin/hf

# ---- Space entrypoint (restore -> run Open WebUI -> periodic backups) -----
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
    STORAGE_PROVIDER=local

USER 1000
WORKDIR /app/backend
EXPOSE 8080

CMD ["/entrypoint.sh"]
