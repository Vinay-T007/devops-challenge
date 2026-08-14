const express = require('express');
const { createClient } = require('redis');

const app = express();
const PORT = process.env.PORT || 3000;
const REDIS_HOST = process.env.REDIS_HOST || 'redis-svc';
const REDIS_PORT = process.env.REDIS_PORT || '6379';

const client = createClient({
  socket: {
    host: REDIS_HOST,
    port: Number(REDIS_PORT),
    reconnectStrategy: (retries) => Math.min(retries * 100, 3000),
  },
});

let redisReady = false;

client.on('error', (err) => {
  redisReady = false;
  console.error(`[redis] connection error: ${err.message}`);
});

client.on('ready', () => {
  redisReady = true;
  console.log('[redis] connection established');
});

// Connect in the background - do NOT block server startup on this.
// This matters: it lets liveness pass (process is alive) while readiness
// correctly reflects whether the app can actually serve traffic.
client.connect().catch((err) => {
  console.error(`[redis] initial connect failed: ${err.message}`);
});

app.get('/', async (req, res) => {
  if (!redisReady) {
    return res.status(503).json({ error: 'dependency unavailable', dependency: 'redis' });
  }
  try {
    const count = await client.incr('hit_count');
    res.json({
      message: 'hello from devops-challenge backend',
      hits: count,
      pod: process.env.HOSTNAME || 'unknown',
    });
  } catch (err) {
    console.error(`[handler] error: ${err.message}`);
    res.status(500).json({ error: 'internal error' });
  }
});

// Liveness: is the node process itself alive and able to respond?
// Deliberately does NOT check redis - a slow/down dependency should not
// cause Kubernetes to kill and restart a perfectly healthy process.
app.get('/healthz', (req, res) => {
  res.status(200).json({ status: 'alive' });
});

// Readiness: can this pod actually serve real traffic right now?
// This DOES check redis - if the dependency is down, we want the pod
// pulled out of the Service endpoints list until it recovers.
app.get('/readyz', (req, res) => {
  if (redisReady) {
    return res.status(200).json({ status: 'ready' });
  }
  res.status(503).json({ status: 'not ready', reason: 'redis not connected' });
});

app.listen(PORT, () => {
  console.log(`backend listening on :${PORT}, redis target=${REDIS_HOST}:${REDIS_PORT}`);
});
