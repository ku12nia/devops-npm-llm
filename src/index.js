const http = require('http');
const client = require('prom-client');

const port = 3000;

// 1. Kumpulkan metrik default Node.js & HTTP counter
const register = new client.Registry();
client.collectDefaultMetrics({ register });

const httpRequestsTotal = new client.Counter({
  name: 'node_app_http_requests_total',
  help: 'Total HTTP requests received by node-app',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

const server = http.createServer(async (req, res) => {
  if (req.url === '/metrics') {
    res.statusCode = 200;
    res.setHeader('Content-Type', register.contentType);
    res.end(await register.metrics());
    return;
  }

  res.statusCode = 200;
  res.setHeader('Content-Type', 'text/plain');
  httpRequestsTotal.inc({ method: req.method, route: req.url, status_code: 200 });
  res.end('Hello, this is a test of the Jenkins > GitHub > ArgoCD pipeline running successfully on Kubernetes!\n');
});

server.listen(port, () => {
  console.log(`Server is up and on standby at the port. ${port}`);
});