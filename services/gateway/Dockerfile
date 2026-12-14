FROM node:20-alpine

ENV NODE_ENV=production \
    PORT=8080 \
    FRONTEND_DIR=/app/frontend

WORKDIR /app

COPY --chown=node:node services/gateway/package*.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY --chown=node:node services/gateway/src ./src
COPY --chown=node:node frontend ./frontend

USER node

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=3s --start-period=15s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || 8080) + '/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "src/index.js"]
