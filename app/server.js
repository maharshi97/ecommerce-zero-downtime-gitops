'use strict';

require('dotenv').config();

const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const compression = require('compression');
const morgan = require('morgan');
const { createClient } = require('redis');
const { v4: uuidv4 } = require('uuid');
const promClient = require('prom-client');

// ─────────────────────────────────────────────
// Configuration
// ─────────────────────────────────────────────
const PORT = process.env.PORT || 3000;
const REDIS_URL = process.env.REDIS_URL || 'redis://localhost:6379';
const NODE_ENV = process.env.NODE_ENV || 'development';
const VERSION = process.env.VERSION || '1.0.0';

// ─────────────────────────────────────────────
// Prometheus Metrics
// ─────────────────────────────────────────────
const register = new promClient.Registry();
promClient.collectDefaultMetrics({ register });

const httpRequestDuration = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duration of HTTP requests in seconds',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.01, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
  registers: [register],
});

const httpRequestTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'Total number of HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

const activeConnections = new promClient.Gauge({
  name: 'http_active_connections',
  help: 'Number of active HTTP connections',
  registers: [register],
});

const orderCounter = new promClient.Counter({
  name: 'ecommerce_orders_total',
  help: 'Total number of orders created',
  labelNames: ['status'],
  registers: [register],
});

const redisConnectionStatus = new promClient.Gauge({
  name: 'redis_connection_status',
  help: 'Redis connection status (1 = connected, 0 = disconnected)',
  registers: [register],
});

// ─────────────────────────────────────────────
// Redis Client
// ─────────────────────────────────────────────
const redisClient = createClient({ url: REDIS_URL });
let redisConnected = false;

redisClient.on('connect', () => {
  console.log('[Redis] Connected successfully');
  redisConnected = true;
  redisConnectionStatus.set(1);
});

redisClient.on('error', (err) => {
  console.error('[Redis] Connection error:', err.message);
  redisConnected = false;
  redisConnectionStatus.set(0);
});

redisClient.on('reconnecting', () => {
  console.log('[Redis] Reconnecting...');
});

// ─────────────────────────────────────────────
// Seed Data — Product Catalog
// ─────────────────────────────────────────────
const SEED_PRODUCTS = [
  { id: 'prod-001', name: 'Wireless Noise-Cancelling Headphones', category: 'electronics', price: 299.99, stock: 150 },
  { id: 'prod-002', name: 'Mechanical Keyboard RGB', category: 'electronics', price: 149.99, stock: 300 },
  { id: 'prod-003', name: 'Ultra-Wide 34" Monitor', category: 'electronics', price: 599.99, stock: 75 },
  { id: 'prod-004', name: 'Ergonomic Standing Desk', category: 'furniture', price: 449.99, stock: 50 },
  { id: 'prod-005', name: 'Premium Laptop Backpack', category: 'accessories', price: 79.99, stock: 500 },
  { id: 'prod-006', name: 'USB-C Docking Station', category: 'electronics', price: 189.99, stock: 200 },
  { id: 'prod-007', name: 'Wireless Charging Pad', category: 'accessories', price: 39.99, stock: 1000 },
  { id: 'prod-008', name: 'Smart LED Desk Lamp', category: 'furniture', price: 69.99, stock: 250 },
];

async function seedProducts() {
  try {
    const existing = await redisClient.get('products');
    if (!existing) {
      await redisClient.set('products', JSON.stringify(SEED_PRODUCTS));
      console.log('[Seed] Product catalog loaded with', SEED_PRODUCTS.length, 'items');
    }
  } catch (err) {
    console.error('[Seed] Failed to seed products:', err.message);
  }
}

// ─────────────────────────────────────────────
// Express App
// ─────────────────────────────────────────────
const app = express();

app.use(helmet());
app.use(cors());
app.use(compression());
app.use(express.json());
app.use(morgan('combined'));

// Track active connections
app.use((req, res, next) => {
  activeConnections.inc();
  res.on('finish', () => {
    activeConnections.dec();
  });
  next();
});

// Metrics middleware — track request duration and count
app.use((req, res, next) => {
  const start = process.hrtime.bigint();
  res.on('finish', () => {
    const durationMs = Number(process.hrtime.bigint() - start) / 1e9;
    const route = req.route ? req.route.path : req.path;
    const labels = {
      method: req.method,
      route: route,
      status_code: res.statusCode,
    };
    httpRequestDuration.observe(labels, durationMs);
    httpRequestTotal.inc(labels);
  });
  next();
});

// ─────────────────────────────────────────────
// Health & Readiness Endpoints
// ─────────────────────────────────────────────
app.get('/health', (req, res) => {
  res.status(200).json({
    status: 'healthy',
    version: VERSION,
    uptime: process.uptime(),
    timestamp: new Date().toISOString(),
    environment: NODE_ENV,
  });
});

app.get('/ready', async (req, res) => {
  try {
    if (!redisConnected) {
      return res.status(503).json({
        status: 'not_ready',
        reason: 'Redis connection unavailable',
      });
    }
    await redisClient.ping();
    res.status(200).json({
      status: 'ready',
      redis: 'connected',
      version: VERSION,
    });
  } catch (err) {
    res.status(503).json({
      status: 'not_ready',
      reason: err.message,
    });
  }
});

// ─────────────────────────────────────────────
// Prometheus Metrics Endpoint
// ─────────────────────────────────────────────
app.get('/metrics', async (req, res) => {
  try {
    res.set('Content-Type', register.contentType);
    res.end(await register.metrics());
  } catch (err) {
    res.status(500).end(err.message);
  }
});

// ─────────────────────────────────────────────
// API Routes — Products
// ─────────────────────────────────────────────
app.get('/api/products', async (req, res) => {
  try {
    const cached = await redisClient.get('products');
    if (cached) {
      const products = JSON.parse(cached);
      const { category } = req.query;
      const filtered = category
        ? products.filter((p) => p.category === category)
        : products;
      return res.json({
        success: true,
        count: filtered.length,
        data: filtered,
        source: 'cache',
      });
    }
    res.json({ success: true, count: 0, data: [], source: 'empty' });
  } catch (err) {
    console.error('[Products] Error:', err.message);
    res.status(500).json({ success: false, error: 'Failed to fetch products' });
  }
});

app.get('/api/products/:id', async (req, res) => {
  try {
    const cached = await redisClient.get('products');
    if (cached) {
      const products = JSON.parse(cached);
      const product = products.find((p) => p.id === req.params.id);
      if (product) {
        return res.json({ success: true, data: product });
      }
    }
    res.status(404).json({ success: false, error: 'Product not found' });
  } catch (err) {
    console.error('[Products] Error:', err.message);
    res.status(500).json({ success: false, error: 'Failed to fetch product' });
  }
});

// ─────────────────────────────────────────────
// API Routes — Orders
// ─────────────────────────────────────────────
app.post('/api/orders', async (req, res) => {
  try {
    const { productId, quantity, customerEmail } = req.body;

    if (!productId || !quantity || !customerEmail) {
      return res.status(400).json({
        success: false,
        error: 'Missing required fields: productId, quantity, customerEmail',
      });
    }

    // Validate product exists
    const cached = await redisClient.get('products');
    const products = cached ? JSON.parse(cached) : [];
    const product = products.find((p) => p.id === productId);

    if (!product) {
      return res.status(404).json({ success: false, error: 'Product not found' });
    }

    if (product.stock < quantity) {
      return res.status(409).json({ success: false, error: 'Insufficient stock' });
    }

    // Create order
    const order = {
      id: `order-${uuidv4()}`,
      productId,
      productName: product.name,
      quantity: parseInt(quantity, 10),
      unitPrice: product.price,
      totalPrice: product.price * parseInt(quantity, 10),
      customerEmail,
      status: 'confirmed',
      createdAt: new Date().toISOString(),
    };

    // Store order in Redis
    await redisClient.set(`order:${order.id}`, JSON.stringify(order), { EX: 86400 });

    // Publish order event for downstream consumers
    await redisClient.publish('orders:new', JSON.stringify(order));

    // Update stock
    product.stock -= parseInt(quantity, 10);
    await redisClient.set('products', JSON.stringify(products));

    orderCounter.inc({ status: 'confirmed' });

    console.log(`[Orders] Created order ${order.id} for ${customerEmail}`);

    res.status(201).json({ success: true, data: order });
  } catch (err) {
    console.error('[Orders] Error:', err.message);
    orderCounter.inc({ status: 'failed' });
    res.status(500).json({ success: false, error: 'Failed to create order' });
  }
});

app.get('/api/orders/:id', async (req, res) => {
  try {
    const orderData = await redisClient.get(`order:${req.params.id}`);
    if (!orderData) {
      return res.status(404).json({ success: false, error: 'Order not found' });
    }
    res.json({ success: true, data: JSON.parse(orderData) });
  } catch (err) {
    console.error('[Orders] Error:', err.message);
    res.status(500).json({ success: false, error: 'Failed to fetch order' });
  }
});

// ─────────────────────────────────────────────
// 404 Handler
// ─────────────────────────────────────────────
app.use((req, res) => {
  res.status(404).json({ success: false, error: 'Route not found' });
});

// ─────────────────────────────────────────────
// Error Handler
// ─────────────────────────────────────────────
app.use((err, req, res, _next) => {
  console.error('[Error]', err.stack);
  res.status(500).json({ success: false, error: 'Internal server error' });
});

// ─────────────────────────────────────────────
// Server Start + Graceful Shutdown
// ─────────────────────────────────────────────
let server;

async function start() {
  try {
    await redisClient.connect();
    await seedProducts();

    server = app.listen(PORT, () => {
      console.log(`[Server] E-Commerce API v${VERSION} running on port ${PORT}`);
      console.log(`[Server] Environment: ${NODE_ENV}`);
      console.log(`[Server] Health: http://localhost:${PORT}/health`);
      console.log(`[Server] Metrics: http://localhost:${PORT}/metrics`);
    });
  } catch (err) {
    console.error('[Server] Failed to start:', err.message);
    process.exit(1);
  }
}

async function shutdown(signal) {
  console.log(`\n[Server] Received ${signal}. Starting graceful shutdown...`);

  // Stop accepting new connections
  if (server) {
    server.close(() => {
      console.log('[Server] HTTP server closed');
    });
  }

  // Close Redis connection
  try {
    await redisClient.quit();
    console.log('[Server] Redis connection closed');
  } catch (err) {
    console.error('[Server] Error closing Redis:', err.message);
  }

  console.log('[Server] Graceful shutdown complete');
  process.exit(0);
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));

start();

module.exports = app;
