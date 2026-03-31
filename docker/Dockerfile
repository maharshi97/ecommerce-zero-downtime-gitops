# ─────────────────────────────────────────────
# Stage 1: Build dependencies
# ─────────────────────────────────────────────
FROM node:20-alpine AS builder

WORKDIR /build

# Copy dependency files first for layer caching
COPY app/package.json app/package-lock.json* ./

# Install production dependencies only
RUN npm ci --only=production && npm cache clean --force

# ─────────────────────────────────────────────
# Stage 2: Production image
# ─────────────────────────────────────────────
FROM node:20-alpine AS production

# Security: Add non-root user
RUN addgroup -g 1001 -S appgroup && \
    adduser -u 1001 -S appuser -G appgroup

WORKDIR /app

# Copy production dependencies from builder
COPY --from=builder /build/node_modules ./node_modules

# Copy application source
COPY app/server.js ./
COPY app/package.json ./

# Set environment variables
ENV NODE_ENV=production \
    PORT=3000

# Expose application port
EXPOSE 3000

# Health check for container orchestrators
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://localhost:3000/health || exit 1

# Run as non-root user
USER appuser

# Start the application
CMD ["node", "server.js"]
