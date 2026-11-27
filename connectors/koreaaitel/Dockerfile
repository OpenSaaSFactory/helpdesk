FROM node:24-bookworm-slim
WORKDIR /app
COPY --chown=node:node adapter.mjs server.mjs ./
USER node
EXPOSE 3000
CMD ["node", "server.mjs"]
