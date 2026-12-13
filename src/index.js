const http = require('http');
const port = 3000;

const server = http.createServer((req, res) => {
  res.statusCode = 200;
  res.setHeader('Content-Type', 'text/plain');
  res.end('Hello, this is a test of the Jenkins > GitHub > ArgoCD pipeline running successfully on Kubernetes!\n');
});

server.listen(port, () => {
  console.log(`Server is up and on standby at the port. ${port}`);
  const LOG_INTERVAL = 1000; // 1000 ms = 1 detik (ganti ke 10 kalau memang sengaja stress-test)
  const BURST_COUNT = 100;

  setInterval(() => {
    for (let i = 0; i < BURST_COUNT; i += 1) {
      console.log(`Thanos log test at ${new Date().toISOString()}`);
    }
  }, LOG_INTERVAL);
});