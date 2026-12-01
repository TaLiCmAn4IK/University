const http = require('http');
const url = require('url');
const fs = require('fs');
const path = require('path');
const readline = require('readline');
const DB = require('./DB');

const db = new DB();

let requestCount = 0;
let commitCount = 0;

let stopServerTimer = null; //sd
let commitInterval = null; //sc
let statsTimer = null; //ss
let statsStartTime = null; // начало сбора статы
let statsFinishTime = null; // конец сбора статы
let isCollectingStats = false; // если стата собирается

db.on('GET', () => console.log('[DB] событие GET'));
db.on('POST', () => console.log('[DB] событие POST'));
db.on('PUT', () => console.log('[DB] событие PUT'));
db.on('DELETE', () => console.log('[DB] событие DELETE'));
db.on('COMMIT', () => {
    commitCount++;
    console.log('[DB] событие COMMIT, всего фиксаций:', commitCount);
});

function formatDate(date) {
    if (!date) return '';
    const pad = (n) => n.toString().padStart(2, '0');
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ` +
           `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
}

const server = http.createServer((req, res) => {
    requestCount++;
    const parsedUrl = url.parse(req.url, true);

    if (req.method === 'GET' && parsedUrl.pathname === '/') {
        const filePath = path.join(__dirname, 'index.html');
        fs.readFile(filePath, 'utf8', (err, html) => {
            if (err) {
                res.writeHead(500);
                res.end('Error reading HTML file');
            } else {
                res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
                res.end(html);
            }
        });
        return;
    }

    if (req.method === 'GET' && parsedUrl.pathname === '/api/ss') {
        const result = {
            start: formatDate(statsStartTime),
            finish: isCollectingStats ? '' : formatDate(statsFinishTime),
            request: requestCount,
            commit: commitCount
        };
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify(result));
        return;
    }

    if (parsedUrl.pathname === '/api/db') {
        if (req.method === 'GET') {
            const data = db.select();
            res.writeHead(200, { 'Content-Type': 'application/json' });
            res.end(JSON.stringify(data));
        } 
        else if (req.method === 'POST' || req.method === 'PUT') {
            let body = '';
            req.on('data', chunk => body += chunk.toString());
            req.on('end', () => {
                try {
                    const json = JSON.parse(body);
                    const result = req.method === 'POST' ? db.insert(json) : db.update(json);
                    if (result) {
                        res.writeHead(200, { 'Content-Type': 'application/json' });
                        res.end(JSON.stringify(result));
                    } else {
                        res.writeHead(404, { 'Content-Type': 'application/json' });
                        res.end(JSON.stringify({ error: 'Row not found' }));
                    }
                } catch (e) {
                    res.writeHead(400, { 'Content-Type': 'application/json' });
                    res.end(JSON.stringify({ error: 'Invalid JSON' }));
                }
            });
        } 
        else if (req.method === 'DELETE') {
            const id = parseInt(parsedUrl.query.id, 10);
            if (isNaN(id)) {
                res.writeHead(400, { 'Content-Type': 'application/json' });
                return res.end(JSON.stringify({ error: 'Invalid id' }));
            }
            const result = db.delete(id);
            if (result) {
                res.writeHead(200, { 'Content-Type': 'application/json' });
                res.end(JSON.stringify(result));
            } else {
                res.writeHead(404, { 'Content-Type': 'application/json' });
                res.end(JSON.stringify({ error: 'Row not found' }));
            }
        } else {
            res.writeHead(405);
            res.end('Method Not Allowed');
        }
    } else {
        res.writeHead(404);
        res.end('Not Found');
    }
});

server.listen(5001, () => {
    console.log('05-01 Server running at http://localhost:5001/');
});

const rl = readline.createInterface({
    input: process.stdin,
    output: process.stdout,
    prompt: '> '
});
rl.prompt();

rl.on('line', (line) => {
    const parts = line.trim().split(/\s+/);
    const command = parts[0];
    const param = parts[1];

    if (command === 'sd') { // остановка сервера
        if (stopServerTimer) {
            clearTimeout(stopServerTimer);
            stopServerTimer = null;
            console.log('Остановка сервера отменена.');
        }

        if (param !== undefined) {
            const seconds = parseInt(param, 10);
            if (!isNaN(seconds)) {
                console.log(`Сервер будет остановлен через ${seconds} сек.`);
                stopServerTimer = setTimeout(() => {
                    console.log('Останавливаем сервер...');
                    process.exit(0);
                }, seconds * 1000);
            }
        }
    }

    else if (command === 'sc') { // фиксация
        if (commitInterval) {
            clearInterval(commitInterval);
            commitInterval = null;
            console.log('Периодическая фиксация остановлена.');
        }

        if (param !== undefined) {
            const seconds = parseInt(param, 10);
            if (!isNaN(seconds)) {
                console.log(`Периодическая фиксация каждые ${seconds} сек.`);
                commitInterval = setInterval(() => {
                    db.commit();
                }, seconds * 1000);
                commitInterval.unref(); 
                // Отвязываем таймер от Event Loop, чтобы он не мешал остановке
            }
        }
    }

    else if (command === 'ss') { // сбор статистики
        if (statsTimer) {
            clearTimeout(statsTimer);
            statsTimer = null;
            isCollectingStats = false;
            statsFinishTime = new Date();
            console.log('Сбор статистики остановлен.');
        }

        if (param !== undefined) {
            const seconds = parseInt(param, 10);
            if (!isNaN(seconds)) {
                statsStartTime = new Date();
                statsFinishTime = null;
                isCollectingStats = true;
                console.log(`Сбор статистики запущен на ${seconds} сек.`);

                statsTimer = setTimeout(() => {
                    isCollectingStats = false;
                    statsFinishTime = new Date();
                    statsTimer = null;
                    console.log('Сбор статистики завершён.');
                }, seconds * 1000);

                statsTimer.unref();
            }
        }
    }

    else {
        console.log('Неизвестная команда. Доступно: sd, sc, ss');
    }

    rl.prompt();
});