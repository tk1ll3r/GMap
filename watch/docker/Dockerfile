FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates git && rm -rf /var/lib/apt/lists/*
RUN npm config set fetch-retries 8 && npm config set fetch-timeout 120000 && npm install -g aiot-toolkit@2.0.5
