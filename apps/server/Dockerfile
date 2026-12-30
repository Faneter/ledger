FROM node:24-slim

WORKDIR /app

RUN npm install -g pnpm@11

# Copy workspace manifests first for layer caching
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml tsconfig.base.json tsconfig.json ./
COPY packages/core/package.json ./packages/core/
COPY packages/db/package.json ./packages/db/
COPY apps/client/package.json ./apps/client/
COPY apps/server/package.json ./apps/server/

RUN pnpm install --frozen-lockfile --filter . --filter @ledger/server...

# Copy server and shared workspace sources (includes embedded core-rs WASM)
COPY packages/core ./packages/core
COPY packages/db ./packages/db
COPY apps/server ./apps/server

ENV HOST=0.0.0.0 \
    PORT=3456 \
    DB_PATH=/data/ledger-server.db \
    BACKUP_DIR=/data/backups \
    SERVE_STATIC=false \
    NODE_ENV=production

VOLUME ["/data"]
EXPOSE 3456

WORKDIR /app/apps/server

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3456)+'/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "--import", "./register-ts.mjs", "src/index.ts"]
