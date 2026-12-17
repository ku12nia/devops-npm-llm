import express from 'express';
import path from 'path';
import { fileURLToPath } from 'url';
import client from 'prom-client';
import { getLlama, LlamaChatSession } from 'node-llama-cpp';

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

// --- 2. Load Model LLM Lokal Sekali saat Startup ---
const MODEL_PATH = path.join(__dirname, 'models', 'qwen2.5-0.5b-instruct-q4_k_m.gguf');
let context = null;

async function initAI() {
  console.log('Memuat model LLM lokal...');
  const llama = await getLlama();
  const model = await llama.loadModel({ modelPath: MODEL_PATH });
  context = await model.createContext({
    contextSize: 1024,
    threads: 4,
  });
  console.log('Model LLM siap melayani request!');
}

// --- 3. Routes ---
app.post('/ask', async (req, res) => {
  if (!context) return res.status(503).json({ error: 'Model AI masih loading, coba beberapa detik lagi.' });

  const prompt = typeof req.body?.prompt === 'string' && req.body.prompt.trim()
    ? req.body.prompt.trim()
    : 'Halo! Perkenalkan dirimu secara singkat dalam 1 kalimat.';
  const endTimer = aiInferenceDuration.startTimer();
  const sequence = context.getSequence();

  try {
    const session = new LlamaChatSession({
      contextSequence: sequence,
      systemPrompt: 'Jawab pertanyaan secara singkat, padat, dan tuntas dalam 1 paragraf (maksimal 3 kalimat). Jangan gunakan daftar bernomor.',
    });

    const answer = await session.prompt(prompt, {
      maxTokens: 200,
      temperature: 0.4,
      repeatPenalty: {
        penalty: 1.2,
        lastTokens: 64,
      },
    });

    const durationSec = endTimer();
    res.json({
      model: 'Qwen2.5-0.5B-Instruct',
      duration_seconds: Number(durationSec.toFixed(2)),
      prompt,
      answer,
    });
  } catch (err) {
    endTimer();
    res.status(500).json({ error: err.message });
  } finally {
    sequence.dispose();
  }
});

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, async () => {
  console.log(`Server berjalan di port ${PORT}`);
  await initAI();
});