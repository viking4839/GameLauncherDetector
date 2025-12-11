const express = require("express");
const cors = require("cors");
const fs = require("fs-extra");
const path = require("path");
const http = require("http");
const { Server } = require("socket.io");

// === CONFIGURATION ===
const app = express();
const PORT = process.env.PORT || 8080;
const LOG_DIR = path.join(__dirname, "logs");
const METADATA_DIR = path.join(__dirname, "metadata");
const MAX_LOG_SIZE = 10 * 1024 * 1024; // 10MB
const RATE_LIMIT_WINDOW = 60 * 1000; // 1 minute
const RATE_LIMIT_MAX = 20; // Max requests per window

// === MIDDLEWARE ===
app.use(cors());
app.use(express.json({ limit: "10mb" }));
app.use(express.static("public"));

// Enhanced request logger
app.use((req, res, next) => {
    const timestamp = new Date().toISOString();
    const clientIP = req.ip || req.connection.remoteAddress;
    const userAgent = req.get('User-Agent') || 'Unknown';

    console.log(`[${timestamp}] ${req.method} ${req.path} from ${clientIP} - ${userAgent}`);

    // Log the response when finished
    res.on('finish', () => {
        console.log(`[${timestamp}] ${req.method} ${req.path} - ${res.statusCode} ${res.statusMessage}`);
    });

    next();
});

// === SERVER SETUP ===
const server = http.createServer(app);
const io = new Server(server, {
    cors: {
        origin: "*",
        methods: ["GET", "POST"]
    }
});

// === RATE LIMITING ===
const rateLimitMap = new Map();

function checkRateLimit(computerId) {
    const now = Date.now();
    const clientData = rateLimitMap.get(computerId) || { count: 0, windowStart: now };

    if (now - clientData.windowStart > RATE_LIMIT_WINDOW) {
        clientData.count = 0;
        clientData.windowStart = now;
    }

    clientData.count++;
    rateLimitMap.set(computerId, clientData);

    return clientData.count <= RATE_LIMIT_MAX;
}

// === HELPER FUNCTIONS ===
async function ensureDirectories() {
    await fs.ensureDir(LOG_DIR);
    await fs.ensureDir(METADATA_DIR);
    console.log("✅ Directories initialized");
}

async function saveMetadata(computerId, data) {
    try {
        const metaPath = path.join(METADATA_DIR, `${computerId}_meta.json`);
        let existing = { logs: [], lastSync: null, totalSyncs: 0 };

        if (await fs.pathExists(metaPath)) {
            existing = await fs.readJson(metaPath);
        }

        existing.lastSync = data.timestamp;
        existing.totalSyncs++;
        existing.logs.push({
            timestamp: data.timestamp,
            fileCount: data.fileCount || 0,
            syncType: data.syncType || "unknown"
        });

        // Keep only last 100 sync records
        if (existing.logs.length > 100) {
            existing.logs = existing.logs.slice(-100);
        }

        await fs.writeJson(metaPath, existing, { spaces: 2 });
    } catch (err) {
        console.error("Error saving metadata:", err.message);
    }
}

async function appendIncrementalLog(computerId, fileName, newContent) {
    const compDir = path.join(LOG_DIR, computerId);
    await fs.ensureDir(compDir);

    const filePath = path.join(compDir, fileName);

    // Check file size before appending
    if (await fs.pathExists(filePath)) {
        const stats = await fs.stat(filePath);
        if (stats.size > MAX_LOG_SIZE) {
            throw new Error(`Log file ${fileName} exceeds maximum size`);
        }
    }

    await fs.appendFile(filePath, "\n" + newContent);
    return filePath;
}

async function getComputerStats(computerId) {
    const compDir = path.join(LOG_DIR, computerId);
    const metaPath = path.join(METADATA_DIR, `${computerId}_meta.json`);

    const stats = {
        computerId: computerId,
        logFileCount: 0,
        totalSize: 0,
        lastSync: null,
        totalSyncs: 0
    };

    if (await fs.pathExists(compDir)) {
        const files = await fs.readdir(compDir);
        stats.logFileCount = files.filter(f => f.endsWith('.txt')).length;

        for (const file of files) {
            const filePath = path.join(compDir, file);
            const fileStats = await fs.stat(filePath);
            stats.totalSize += fileStats.size;
        }
    }

    if (await fs.pathExists(metaPath)) {
        const meta = await fs.readJson(metaPath);
        stats.lastSync = meta.lastSync;
        stats.totalSyncs = meta.totalSyncs;
    }

    return stats;
}

// === SOCKET.IO ===
io.on("connection", (socket) => {
    console.log("🔌 Client connected:", socket.id);

    socket.on("disconnect", () => {
        console.log("🔌 Client disconnected:", socket.id);
    });

    socket.on("requestStats", async () => {
        try {
            const computers = await fs.readdir(LOG_DIR);
            const stats = [];

            for (const comp of computers) {
                const compStats = await getComputerStats(comp);
                stats.push(compStats);
            }

            socket.emit("stats", stats);
        } catch (err) {
            console.error("Error sending stats:", err.message);
            socket.emit("error", { message: "Failed to fetch statistics" });
        }
    });
});

// === ROUTES ===

// Enhanced health check
app.get("/api/health", async (req, res) => {
    try {
        const os = require('os');

        res.json({
            status: "healthy",
            uptime: process.uptime(),
            timestamp: new Date().toISOString(),
            version: "2.1",
            memory: {
                used: process.memoryUsage(),
                system: os.totalmem() - os.freemem(),
                total: os.totalmem()
            },
            load: os.loadavg(),
            connections: io.engine.clientsCount
        });
    } catch (err) {
        res.json({
            status: "healthy",
            uptime: process.uptime(),
            timestamp: new Date().toISOString(),
            version: "2.1",
            warning: "System stats partially unavailable"
        });
    }
});

// Get all computers
app.get("/api/computers", async (req, res) => {
    try {
        const computers = await fs.readdir(LOG_DIR);
        const stats = [];

        for (const comp of computers) {
            const compStats = await getComputerStats(comp);
            stats.push(compStats);
        }

        res.json({ computers: stats });
    } catch (err) {
        console.error("❌ Error fetching computers:", err);
        res.status(500).json({ error: "Failed to fetch computers" });
    }
});

// Get logs for a specific computer
app.get("/api/logs/:computerId", async (req, res) => {
    try {
        const { computerId } = req.params;
        const compDir = path.join(LOG_DIR, computerId);

        if (!(await fs.pathExists(compDir))) {
            return res.status(404).json({ error: "Computer not found" });
        }

        const files = await fs.readdir(compDir);
        const logs = [];

        for (const file of files) {
            if (file.endsWith('.txt')) {
                const filePath = path.join(compDir, file);
                const content = await fs.readFile(filePath, 'utf8');
                const stats = await fs.stat(filePath);

                logs.push({
                    fileName: file,
                    size: stats.size,
                    modified: stats.mtime,
                    lineCount: content.split('\n').length,
                    preview: content.split('\n').slice(0, 5).join('\n')
                });
            }
        }

        res.json({ computerId: computerId, logs: logs });
    } catch (err) {
        console.error("❌ Error fetching logs:", err);
        res.status(500).json({ error: "Failed to fetch logs" });
    }
});

// Download specific log file
app.get("/api/logs/:computerId/:fileName", async (req, res) => {
    try {
        const { computerId, fileName } = req.params;
        const filePath = path.join(LOG_DIR, computerId, fileName);

        if (!(await fs.pathExists(filePath))) {
            return res.status(404).json({ error: "Log file not found" });
        }

        res.download(filePath);
    } catch (err) {
        console.error("❌ Error downloading log:", err);
        res.status(500).json({ error: "Failed to download log" });
    }
});

// Main log upload endpoint (incremental sync)
app.post("/api/logs", async (req, res) => {
    try {
        const { computerId, timestamp, logFiles, syncType } = req.body;

        // Validation
        if (!computerId || !logFiles || !Array.isArray(logFiles)) {
            return res.status(400).json({
                error: "Invalid data format",
                required: ["computerId", "logFiles"]
            });
        }

        // Rate limiting
        if (!checkRateLimit(computerId)) {
            return res.status(429).json({
                error: "Rate limit exceeded",
                retryAfter: 60
            });
        }

        const compDir = path.join(LOG_DIR, computerId);
        await fs.ensureDir(compDir);

        let processedFiles = 0;
        const results = [];

        for (const log of logFiles) {
            try {
                const { fileName, newContent, incrementalUpdate, content, fileSize, date } = log;

                if (!fileName) {
                    results.push({ fileName: "unknown", success: false, error: "Missing fileName" });
                    continue;
                }

                let filePath;
                let operation = "unknown";

                if (incrementalUpdate && newContent) {
                    // Append new content (incremental update)
                    filePath = await appendIncrementalLog(computerId, fileName, newContent);
                    operation = "append";
                } else if (content) {
                    // Full file write or overwrite
                    filePath = path.join(compDir, fileName);

                    // Extract actual log content from the PowerShell file object
                    // In the single upload endpoint, replace the content handling:
                    let contentString;
                    if (typeof content === 'string') {
                        contentString = content;
                    } else if (typeof content === 'object' && content.value) {
                        contentString = content.value; // Extract actual log content
                    } else if (typeof content === 'object') {
                        contentString = JSON.stringify(content, null, 2);
                    } else {
                        contentString = String(content);
                    }

                    // Check if file exists and compare content to avoid unnecessary writes
                    if (await fs.pathExists(filePath)) {
                        const existingContent = await fs.readFile(filePath, 'utf8');
                        if (existingContent === contentString) {
                            results.push({
                                fileName: fileName,
                                success: true,
                                operation: "skipped",
                                reason: "content unchanged"
                            });
                            processedFiles++;
                            continue;
                        }
                    }

                    await fs.writeFile(filePath, contentString);
                    operation = "write";
                }

                processedFiles++;
                results.push({
                    fileName: fileName,
                    success: true,
                    path: filePath,
                    operation: operation,
                    size: content?.length || newContent?.length || 0
                });

            } catch (fileErr) {
                console.error(`❌ Error processing ${log.fileName || 'unknown'}:`, fileErr);
                results.push({
                    fileName: log.fileName || "unknown",
                    success: false,
                    error: fileErr.message
                });
            }
        }

        // Save metadata
        await saveMetadata(computerId, {
            timestamp: timestamp || new Date().toISOString(),
            fileCount: processedFiles,
            syncType: syncType || "batch"
        });

        // Broadcast to connected clients
        io.emit("newLogs", {
            computerId: computerId,
            count: processedFiles,
            timestamp: new Date().toISOString(),
            results: results
        });

        console.log(`✅ Processed ${processedFiles}/${logFiles.length} log(s) from ${computerId}`);

        res.json({
            success: true,
            message: `Processed ${processedFiles} logs`,
            results: results,
            processedCount: processedFiles,
            totalCount: logFiles.length
        });

    } catch (err) {
        console.error("❌ Error saving logs:", err);
        res.status(500).json({
            error: "Server error",
            details: err.message
        });
    }
});

// Legacy single log upload endpoint
app.post("/api/logs/upload", async (req, res) => {
    try {
        const { computerId, fileName, content } = req.body;

        if (!computerId || !fileName || !content) {
            return res.status(400).json({
                error: "Missing required fields",
                required: ["computerId", "fileName", "content"]
            });
        }

        // Rate limiting
        if (!checkRateLimit(computerId)) {
            return res.status(429).json({
                error: "Rate limit exceeded",
                retryAfter: 60
            });
        }

        const compDir = path.join(LOG_DIR, computerId);
        await fs.ensureDir(compDir);

        const filePath = path.join(compDir, fileName);

        // Check if content is the same to avoid unnecessary writes
        if (await fs.pathExists(filePath)) {
            const existingContent = await fs.readFile(filePath, 'utf8');
            if (existingContent === content) {
                return res.json({
                    success: true,
                    operation: "skipped",
                    reason: "content unchanged",
                    filePath: filePath
                });
            }
        }

        await fs.writeFile(filePath, content);

        await saveMetadata(computerId, {
            timestamp: new Date().toISOString(),
            fileCount: 1,
            syncType: "single"
        });

        io.emit("newLog", {
            computerId: computerId,
            fileName: fileName,
            size: content.length,
            timestamp: new Date().toISOString()
        });

        console.log(`💾 Saved log from ${computerId}: ${fileName}`);

        res.json({
            success: true,
            filePath: filePath,
            size: content.length,
            operation: "write"
        });

    } catch (err) {
        console.error("❌ Error saving log:", err);
        res.status(500).json({
            error: "Server error",
            details: err.message
        });
    }
});

// Get statistics dashboard data
app.get("/api/stats", async (req, res) => {
    try {
        const computers = await fs.readdir(LOG_DIR);
        const allStats = [];

        for (const comp of computers) {
            const compStats = await getComputerStats(comp);
            allStats.push(compStats);
        }

        const totalLogs = allStats.reduce((sum, s) => sum + s.logFileCount, 0);
        const totalSize = allStats.reduce((sum, s) => sum + s.totalSize, 0);
        const totalSyncs = allStats.reduce((sum, s) => sum + s.totalSyncs, 0);

        res.json({
            summary: {
                totalComputers: computers.length,
                totalLogs: totalLogs,
                totalSize: totalSize,
                totalSyncs: totalSyncs,
                averageLogsPerComputer: computers.length > 0
                    ? Math.round(totalLogs / computers.length)
                    : 0
            },
            computers: allStats,
            serverUptime: process.uptime(),
            timestamp: new Date().toISOString(),
            activeConnections: io.engine.clientsCount
        });
    } catch (err) {
        console.error("❌ Error fetching stats:", err);
        res.status(500).json({ error: "Failed to fetch statistics" });
    }
});

// Delete logs for a computer
app.delete("/api/logs/:computerId", async (req, res) => {
    try {
        const { computerId } = req.params;
        const compDir = path.join(LOG_DIR, computerId);
        const metaPath = path.join(METADATA_DIR, `${computerId}_meta.json`);

        if (await fs.pathExists(compDir)) {
            await fs.remove(compDir);
        }

        if (await fs.pathExists(metaPath)) {
            await fs.remove(metaPath);
        }

        io.emit("computerDeleted", { computerId: computerId });
        console.log(`🗑️ Deleted logs for ${computerId}`);

        res.json({
            success: true,
            message: `Deleted all logs for ${computerId}`
        });
    } catch (err) {
        console.error("❌ Error deleting logs:", err);
        res.status(500).json({ error: "Failed to delete logs" });
    }
});

// Search logs
app.post("/api/logs/search", async (req, res) => {
    try {
        const { computerId, searchTerm, limit = 50 } = req.body;

        if (!computerId || !searchTerm) {
            return res.status(400).json({
                error: "Missing required fields",
                required: ["computerId", "searchTerm"]
            });
        }

        const compDir = path.join(LOG_DIR, computerId);

        if (!(await fs.pathExists(compDir))) {
            return res.status(404).json({ error: "Computer not found" });
        }

        const files = await fs.readdir(compDir);
        const results = [];

        for (const file of files) {
            if (!file.endsWith('.txt')) continue;

            const filePath = path.join(compDir, file);
            const content = await fs.readFile(filePath, 'utf8');
            const lines = content.split('\n');

            const matches = lines
                .map((line, index) => ({
                    line: line,
                    lineNumber: index + 1,
                    file: file
                }))
                .filter(item => item.line.toLowerCase().includes(searchTerm.toLowerCase()));

            if (matches.length > 0) {
                results.push({
                    fileName: file,
                    matchCount: matches.length,
                    matches: matches.slice(0, limit)
                });
            }
        }

        res.json({
            computerId: computerId,
            searchTerm: searchTerm,
            resultCount: results.length,
            results: results
        });

    } catch (err) {
        console.error("❌ Error searching logs:", err);
        res.status(500).json({ error: "Search failed" });
    }
});

// Get server info
app.get("/api/info", (req, res) => {
    res.json({
        version: "2.1",
        features: [
            "Real-time WebSocket updates",
            "Rate limiting",
            "Incremental log updates",
            "Search functionality",
            "Health monitoring",
            "Ngrok compatible"
        ],
        endpoints: {
            "GET /api/health": "Server health check",
            "POST /api/logs": "Upload multiple logs",
            "POST /api/logs/upload": "Upload single log",
            "GET /api/computers": "List all computers",
            "GET /api/logs/:computerId": "Get computer logs",
            "GET /api/stats": "Server statistics",
            "POST /api/logs/search": "Search logs",
            "DELETE /api/logs/:computerId": "Delete computer logs"
        },
        compatibility: {
            powershellScript: "fully compatible",
            ngrok: "supported",
            duckDNS: "supported"
        }
    });
});

// Serve main dashboard
app.get("/", (req, res) => {
    res.sendFile(path.join(__dirname, "public", "index.html"));
});

// Error handling middleware
app.use((err, req, res, next) => {
    console.error("❌ Unhandled error:", err);
    res.status(500).json({
        error: "Internal server error",
        message: err.message
    });
});

// 404 handler
app.use((req, res) => {
    res.status(404).json({
        error: "Not found",
        path: req.path,
        availableEndpoints: [
            "/api/health",
            "/api/logs",
            "/api/computers",
            "/api/stats",
            "/api/info"
        ]
    });
});

// === STARTUP ===
async function startServer() {
    try {
        await ensureDirectories();

        server.listen(PORT, () => {
            console.log("\n╔══════════════════════════════════════════════════╗");
            console.log("║          CENTRAL LOG SERVER - ENHANCED v2.1      ║");
            console.log("╠══════════════════════════════════════════════════╣");
            console.log(`║ Status:          RUNNING                         ║`);
            console.log(`║ Port:            ${PORT.toString().padEnd(32)} ║`);
            console.log(`║ HTTP:            http://localhost:${PORT.toString().padEnd(19)} ║`);
            console.log(`║ Logs Directory:  ${LOG_DIR.substring(0, 32).padEnd(32)} ║`);
            console.log("╠══════════════════════════════════════════════════╣");
            console.log("║ FEATURES:                                        ║");
            console.log("║ ✅ Real-time WebSocket Updates                  ║");
            console.log("║ ✅ Rate Limiting (20 req/min)                   ║");
            console.log("║ ✅ Incremental Log Updates                      ║");
            console.log("║ ✅ Health Monitoring                            ║");
            console.log("║ ✅ Ngrok & DuckDNS Compatible                   ║");
            console.log("╠══════════════════════════════════════════════════╣");
            console.log("║ COMPATIBLE WITH:                                 ║");
            console.log("║ ✅ PowerShell VR Game Logger Script             ║");
            console.log("║ ✅ Ngrok Tunnels                                ║");
            console.log("║ ✅ Direct Local Access                          ║");
            console.log("║ ✅ Port Forwarding                              ║");
            console.log("╚══════════════════════════════════════════════════╝\n");

            console.log("📋 Available Endpoints:");
            console.log("   POST   /api/logs           - Upload multiple logs");
            console.log("   POST   /api/logs/upload    - Upload single log");
            console.log("   GET    /api/computers      - List all computers");
            console.log("   GET    /api/logs/:id       - Get computer logs");
            console.log("   GET    /api/stats          - Server statistics");
            console.log("   GET    /api/health         - Health check");
            console.log("   GET    /api/info           - Server info\n");
        });

        // Cleanup old rate limit entries every 5 minutes
        setInterval(() => {
            const now = Date.now();
            for (const [key, value] of rateLimitMap.entries()) {
                if (now - value.windowStart > RATE_LIMIT_WINDOW * 2) {
                    rateLimitMap.delete(key);
                }
            }
        }, 300000);

    } catch (err) {
        console.error("❌ Failed to start server:", err);
        process.exit(1);
    }
}

// Graceful shutdown
process.on("SIGINT", async () => {
    console.log("\n🛑 Shutting down gracefully...");
    server.close(() => {
        console.log("✅ Server closed");
        process.exit(0);
    });
});

process.on("SIGTERM", async () => {
    console.log("\n🛑 SIGTERM received, shutting down...");
    server.close(() => {
        console.log("✅ Server closed");
        process.exit(0);
    });
});

// === ALL YOUR EXISTING CODE ===

// === ADD THIS RIGHT BEFORE startServer() ===

// Auto-Recovery and Monitoring
process.on('uncaughtException', (error) => {
    console.error('❌ Uncaught Exception:', error);
});

process.on('unhandledRejection', (reason, promise) => {
    console.error('❌ Unhandled Rejection at:', promise, 'reason:', reason);
});

// Memory monitoring
setInterval(() => {
    const used = process.memoryUsage();
    if (used.heapUsed > 500 * 1024 * 1024) {
        console.warn('⚠️ High memory usage:', {
            rss: Math.round(used.rss / 1024 / 1024) + 'MB',
            heapUsed: Math.round(used.heapUsed / 1024 / 1024) + 'MB'
        });
    }
}, 60000);

// Debug endpoint
app.get('/api/debug', (req, res) => {
    res.json({
        status: 'healthy',
        uptime: process.uptime(),
        memory: process.memoryUsage(),
        timestamp: new Date().toISOString()
    });
});


// Start the server
startServer();