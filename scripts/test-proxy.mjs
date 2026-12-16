import http from 'node:http';
import net from 'node:net';
import fs from 'node:fs';
const upstreamPort = Number(process.argv[2]);
const portFile = process.argv[3];
const prefix = '/gotify';
const server = http.createServer((request, response) => {
  if (!request.url.startsWith(prefix + '/')) { response.writeHead(404).end(); return; }
  const upstream = http.request({ hostname: '127.0.0.1', port: upstreamPort, path: request.url.slice(prefix.length), method: request.method, headers: request.headers }, incoming => {
    response.writeHead(incoming.statusCode, incoming.headers);
    incoming.pipe(response);
  });
  upstream.on('error', () => response.writeHead(502).end());
  request.pipe(upstream);
});
server.on('upgrade', (request, socket, head) => {
  if (!request.url.startsWith(prefix + '/')) { socket.destroy(); return; }
  const upstream = net.connect(upstreamPort, '127.0.0.1', () => {
    upstream.write(`${request.method} ${request.url.slice(prefix.length)} HTTP/${request.httpVersion}\r\n`);
    for (let i = 0; i < request.rawHeaders.length; i += 2) upstream.write(`${request.rawHeaders[i]}: ${request.rawHeaders[i + 1]}\r\n`);
    upstream.write('\r\n');
    if (head.length) upstream.write(head);
    socket.pipe(upstream).pipe(socket);
  });
  upstream.on('error', () => socket.destroy());
  socket.on('error', () => upstream.destroy());
});
server.listen(0, '127.0.0.1', () => fs.writeFileSync(portFile, String(server.address().port)));
