import express from 'express';
import path from 'path';
import { fileURLToPath } from 'url';
import client from 'prom-client';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const app = express();
app.use(express.json());

// Serve file statis (index.html, css, js) dari folder public/
app.use(express.static(path.join(__dirname, 'public')));

// --- 1. Setup Prometheus Metrics ---
const register = new client.Registry();
client.collectDefaultMetrics({ register });

const httpRequestsTotal = new client.Counter({
  name: 'node_app_http_requests_total',
  help: 'Total HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

const aiInferenceDuration = new client.Histogram({
  name: 'node_app_ai_inference_duration_seconds',
  help: 'Durasi generasi jawaban LLM lokal dalam detik',
  buckets: [0.5, 1, 2, 5, 10, 20, 30, 60],
  registers: [register],
});

app.use((req, res, next) => {
  if (req.path === '/metrics') return next();
  res.on('finish', () => {
    httpRequestsTotal.inc({
      method: req.method,
      route: req.route ? req.route.path : req.path,
      status_code: res.statusCode,
    });
  });
  next();
});

// --- 2. Konfigurasi Ollama (GPU) ---
const OLLAMA_URL = process.env.OLLAMA_URL || 'http://host.docker.internal:11434/api/chat';
const LLM_MODEL = process.env.LLM_MODEL || 'qwen3:8b';

// --- 3. Routes ---
app.post('/ask', async (req, res) => {
  const prompt = typeof req.body?.prompt === 'string' && req.body.prompt.trim()
    ? req.body.prompt.trim()
    : 'Halo! Perkenalkan dirimu secara singkat dalam 1 kalimat.';

  const endTimer = aiInferenceDuration.startTimer();

  try {
    const response = await fetch(OLLAMA_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: LLM_MODEL,
        messages: [{ role: 'user', content: prompt }],
        stream: false,
        think: false,      // langsung jawab tanpa mikir panjang
        keep_alive: -1
        messages: [
          {
            role: 'system',
            content: 'Jawab pertanyaan secara singkat, padat, dan tuntas dalam 1 paragraf (maksimal 3 kalimat). Jangan gunakan daftar bernomor.',
          },
          { role: 'user', content: prompt },
        ],
        options: {
          num_predict: 512,
          temperature: 0.4,
          repeat_penalty: 1.2,
        },
        stream: false,
      }),
    });

    if (!response.ok) {
      const errText = await response.text();
      throw new Error(`Ollama HTTP ${response.status}: ${errText}`);
    }

    const data = await response.json();
    const durationSec = endTimer();

    res.json({
      model: LLM_MODEL,
      duration_seconds: Number(durationSec.toFixed(2)),
      prompt,
      answer: data.message?.content || '',
    });
  } catch (err) {
    endTimer();
    res.status(500).json({ error: err.message });
  }
});

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
  console.log(`Server berjalan di port ${PORT}`);
  console.log(`Ollama endpoint: ${OLLAMA_URL} | Model: ${LLM_MODEL}`);
});