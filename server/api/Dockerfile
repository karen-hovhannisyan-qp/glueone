# Build from the repository root:  docker build -f server/api/Dockerfile -t gluone-api .
FROM node:22-alpine AS portal
WORKDIR /src/portal
COPY portal/package.json portal/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY portal/ ./
RUN npx vite build --outDir /out/portal --emptyOutDir

FROM node:22-alpine
WORKDIR /srv
ENV NODE_ENV=production PORT=8080
COPY server/api/package.json server/api/package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund
COPY server/api/src ./src
COPY server/api/migrations ./migrations
COPY server/api/public/legal ./public/legal
COPY --from=portal /out/portal ./public/portal
USER node
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
CMD ["node", "src/server.js"]
