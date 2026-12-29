import express from 'express';
import path from 'path';
import { fileURLToPath } from 'url';
import client from 'prom-client';
import * as k8s from '@kubernetes/client-node';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const app = express();
app.use(express.json());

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
  help: 'Local LLM answer generation duration in seconds',
  labelNames: ['mode', 'model'],
  buckets: [0.5, 1, 2, 5, 10, 20, 30, 60, 120],
  registers: [register],
});

const aiToolCallsTotal = new client.Counter({
  name: 'node_app_ai_tool_calls_total',
  help: 'Total MCP/K8s tool calls by LLM',
  labelNames: ['tool_name'],
  registers: [register],
});

// --- 2. Middleware logging and counter ---
app.use((req, res, next) => {
  if (req.path === '/metrics') return next();
  const start = Date.now();
  res.on('finish', () => {
    const durationMs = Date.now() - start;
    httpRequestsTotal.inc({
      method: req.method,
      route: req.route ? req.route.path : req.path,
      status_code: String(res.statusCode),
    });
    console.log(
      JSON.stringify({
        timestamp: new Date().toISOString(),
        method: req.method,
        route: req.route ? req.route.path : req.path,
        status_code: res.statusCode,
        duration_ms: durationMs,
      })
    );
  });
  next();
});

app.use(express.static(path.join(__dirname, 'public')));

// --- 3. Lightweight In-Memory Cache (Redis Alternative for Local Lab) ---
const CACHE_TTL_MS = 5 * 60 * 1000; // TTL calculation in minutes
const responseCache = new Map();

function getCachedAnswer(key) {
  const entry = responseCache.get(key);
  if (!entry) return null;
  if (Date.now() > entry.expiresAt) {
    responseCache.delete(key);
    return null;
  }
  return entry.data;
}

function setCachedAnswer(key, data) {
  if (responseCache.size >= 50) {
    const oldestKey = responseCache.keys().next().value;
    responseCache.delete(oldestKey);
  }
  responseCache.set(key, { data, expiresAt: Date.now() + CACHE_TTL_MS });
}

// --- 4. Setup Kubernetes Client (Read-Only) ---
const kc = new k8s.KubeConfig();
try {
  kc.loadFromCluster(); // Saat jalan di dalam Pod Kubernetes
} catch {
  kc.loadFromDefault(); // Fallback saat testing lokal via kubeconfig
}
const coreV1Api = kc.makeApiClient(k8s.CoreV1Api);
const autoscalingV2Api = kc.makeApiClient(k8s.AutoscalingV2Api);

// --- 4.1 Definition of Tools for Ollama (Tool Calling / MCP Style) ---
const sreTools = [
  {
    type: 'function',
    function: {
      name: 'get_pods_status',
      description: 'Getting the list and status of pods in a specific Kubernetes namespace (including those that are CrashLoopBackOff, Pending, or Running).',
      parameters: {
        type: 'object',
        properties: {
          namespace: { type: 'string', description: 'Nama namespace Kubernetes (default: dev-apps)' },
        },
        required: ['namespace'],
      },
    },
  },
  {
    type: 'function',
    function: {
      name: 'get_pod_logs',
      description: 'Fetching the last log line from a Kubernetes pod to check for errors.',
      parameters: {
        type: 'object',
        properties: {
          namespace: { type: 'string', description: 'Nama namespace Kubernetes' },
          pod_name: { type: 'string', description: 'Nama pod yang akan dicek lognya' },
          tail_lines: { type: 'number', description: 'Jumlah baris log terakhir (maks 50)' },
        },
        required: ['namespace', 'pod_name'],
      },
    },
  },
  {
    type: 'function',
    function: {
      name: 'describe_hpa',
      description: 'Checking the CPU/Memory status and metrics on a HorizontalPodAutoscaler (HPA).',
      parameters: {
        type: 'object',
        properties: {
          namespace: { type: 'string', description: 'Nama namespace Kubernetes' },
          hpa_name: { type: 'string', description: 'Nama HPA (misal: node-app-hpa)' },
        },
        required: ['namespace', 'hpa_name'],
      },
    },
  },
];

async function executeSreTool(name, args = {}) {
  aiToolCallsTotal.inc({ tool_name: name });
  const ns = args.namespace || 'dev-apps';

  try {
    if (name === 'get_pods_status') {
      const res = await coreV1Api.listNamespacedPod({ namespace: ns });
      const items = res.items || res.body?.items || [];
      return JSON.stringify(
        items.map((p) => ({
          name: p.metadata?.name,
          phase: p.status?.phase,
          restarts: p.status?.containerStatuses?.[0]?.restartCount || 0,
          reason: p.status?.containerStatuses?.[0]?.state?.waiting?.reason || null,
        }))
      );
    }

    if (name === 'get_pod_logs') {
      const tailLines = Math.min(Number(args.tail_lines) || 40, 50);
      const res = await coreV1Api.readNamespacedPodLog({
        name: args.pod_name,
        namespace: ns,
        tailLines,
      });
      return typeof res === 'string' ? res : JSON.stringify(res.body || res);
    }

    if (name === 'describe_hpa') {
      const res = await autoscalingV2Api.readNamespacedHorizontalPodAutoscaler({
        name: args.hpa_name,
        namespace: ns,
      });
      const hpa = res.body || res;
      return JSON.stringify({
        name: hpa.metadata?.name,
        minReplicas: hpa.spec?.minReplicas,
        maxReplicas: hpa.spec?.maxReplicas,
        currentReplicas: hpa.status?.currentReplicas,
        desiredReplicas: hpa.status?.desiredReplicas,
        currentMetrics: hpa.status?.currentMetrics || 'UNKNOWN (Check metrics-server & resources.requests)',
        conditions: hpa.status?.conditions,
      });
    }

    return JSON.stringify({ error: `Tool ${name} tidak dikenal` });
  } catch (err) {
    return JSON.stringify({ error: `Gagal eksekusi ${name}: ${err.message}` });
  }
}

// --- 5. Hybrid Ollama Configuration (Fast vs Deep) ---
const OLLAMA_URL = process.env.OLLAMA_URL || 'http://host.docker.internal:11434/api/chat';
const LLM_MODEL_FAST = process.env.LLM_MODEL_FAST || 'qwen3:4b';
const LLM_MODEL_DEEP = process.env.LLM_MODEL_DEEP || 'qwen3:8b';
const DEFAULT_MODE = process.env.LLM_DEFAULT_MODE || 'fast';

const LLM_PROFILES = {
  fast: {
    model: LLM_MODEL_FAST,
    think: false,
    keep_alive: '10m',
    options: {
      num_ctx: 4096,
      num_predict: 512,
      num_gpu: 99,
      temperature: 0.2,
      repeat_penalty: 1.15,
    },
  },
  deep: {
    model: LLM_MODEL_DEEP,
    think: false,
    keep_alive: '5m',
    options: {
      num_ctx: 2048,
      num_predict: 768,
      num_gpu: 99,
      temperature: 0.2,
      repeat_penalty: 1.15,
    },
  },
};

function resolveMode(prompt, requestedMode) {
  if (requestedMode === 'fast' || requestedMode === 'deep') {
    return requestedMode;
  }
  const deepKeywords = [
    '/rca',
    'deep',
    'analisis mendalam',
    'analisa mendalam',
    'akar masalah',
    'postmortem',
    'kenapa degraded',
    'investigate',
  ];
  const lower = prompt.toLowerCase();
  if (deepKeywords.some((kw) => lower.includes(kw))) {
    return 'deep';
  }
  return DEFAULT_MODE === 'deep' ? 'deep' : 'fast';
}

async function callOllama(messages, profile, includeTools = true) {
  const response = await fetch(OLLAMA_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model: profile.model,
      messages,
      ...(includeTools ? { tools: sreTools } : {}),
      options: profile.options,
      stream: false,
      think: profile.think,
      keep_alive: profile.keep_alive,
    }),
  });

  if (!response.ok) {
    const errText = await response.text();
    throw new Error(`Ollama HTTP ${response.status}: ${errText}`);
  }
  return response.json();
}

// --- 6. Routes ---
app.post('/ask', async (req, res) => {
  const prompt = typeof req.body?.prompt === 'string' && req.body.prompt.trim()
    ? req.body.prompt.trim()
    : 'Cek status semua pod di namespace dev-apps.';

  const mode = resolveMode(prompt, req.body?.mode);
  const profile = LLM_PROFILES[mode];
  const bypassCache = Boolean(req.body?.bypass_cache);
  const cacheKey = `${mode}:${prompt.toLowerCase()}`;

  if (!bypassCache) {
    const cached = getCachedAnswer(cacheKey);
    if (cached) {
      return res.json({ ...cached, cached: true, duration_seconds: 0.01 });
    }
  }

  const endTimer = aiInferenceDuration.startTimer({ mode, model: profile.model });
  const usedTools = [];

  try {
    const messages = [
      {
        role: 'system',
        content:
          '/no_think\n' +
          'You are an Autonomous SRE Co-Pilot. You have access to Kubernetes read-only tools (get_pods_status, get_pod_logs, describe_hpa). ' +
          'Use those tools when a user asks about the cluster, pod, log, or HPA status. Give a short, accurate answer in Bahasa Indonesia, include the root cause (RCA) and suggested fixes if there is an error. ' +
          'Never output your internal thinking or monologue.',
      },
      { role: 'user', content: prompt },
    ];

    // Step 6.1: Tool-calling always uses profile.fast so that tool selection is instant & saves VRAM
    let data = await callOllama(messages, LLM_PROFILES.fast, true);
    let assistantMessage = data.message;

    // Step 6.2: If the LLM decides to call a tool
    if (assistantMessage?.tool_calls?.length > 0) {
      messages.push(assistantMessage);
      for (const tc of assistantMessage.tool_calls) {
        const fnName = tc.function?.name;
        const fnArgs = tc.function?.arguments || {};
        usedTools.push(`${fnName}(${JSON.stringify(fnArgs)})`);
        const toolOutput = await executeSreTool(fnName, fnArgs);
        messages.push({
          role: 'tool',
          content: toolOutput,
        });
      }

      // Step 6.3: Rangkuman akhir pakai profile yang dipilih (fast = qwen3:4b, deep = qwen3:8b)
      data = await callOllama(messages, profile, false);
      assistantMessage = data.message;
    }

    const durationSec = endTimer();
    const rawAnswer = assistantMessage?.content || 'Tidak ada jawaban dari model.';
    const cleanAnswer = rawAnswer.replace(/<think>[\s\S]*?<\/think>/gi, '').trim();

    const payload = {
      mode,
      model: profile.model,
      duration_seconds: Number(durationSec.toFixed(2)),
      cached: false,
      tools_used: usedTools,
      prompt,
      answer: cleanAnswer || 'Model tidak mengembalikan jawaban akhir.',
    };

    setCachedAnswer(cacheKey, payload);
    res.json(payload);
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
  console.log(`SRE Co-Pilot berjalan di port ${PORT}`);
  console.log(`Ollama endpoint: ${OLLAMA_URL}`);
  console.log(`Hybrid Mode -> fast: ${LLM_MODEL_FAST} | deep: ${LLM_MODEL_DEEP} | default: ${DEFAULT_MODE}`);
});
