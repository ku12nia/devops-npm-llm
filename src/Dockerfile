FROM node:22-bookworm-slim

# ARG NEXUS_MODEL_URL="http://URL_NEXUS_KAMU/repository/ai-models/qwen/qwen2.5-0.5b-instruct-q4_k_m.gguf"

# RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
#     && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package*.json ./
RUN npm install --omit=dev

# Tarik model GGUF langsung dari Nexus lokal (super cepat & offline-ready)
# RUN mkdir -p /app/models && curl -fSL "${NEXUS_MODEL_URL}" \
#     -o /app/models/qwen2.5-0.5b-instruct-q4_k_m.gguf
# Download model ringan Qwen2.5-0.5B (~400MB) ke dalam image
# RUN mkdir -p /app/models && curl -fSL \
#     "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf" \
#     -o /app/models/qwen2.5-0.5b-instruct-q4_k_m.gguf

COPY . .

EXPOSE 3000
CMD ["npm", "start"]