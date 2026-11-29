# Two stages: the first installs dependencies, the second only holds what is needed to run.

# ---------- Stage 1: dependencies ----------
FROM node:22-alpine AS deps
WORKDIR /app
# Dependencies first: this layer is cached until package files change.
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# ---------- Stage 2: run ----------
FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY --from=deps /app/node_modules ./node_modules
# Code last: it changes most often, so it doesn't invalidate the cached layers above.
COPY src ./src
COPY package.json ./
# Which code is this? CI passes the commit SHA; shown by /api/message.
ARG VERSION=dev
ENV APP_VERSION=$VERSION
# Non-root user (the official node image ships one called "node").
USER node
EXPOSE 8080
CMD ["node", "src/server.js"]
