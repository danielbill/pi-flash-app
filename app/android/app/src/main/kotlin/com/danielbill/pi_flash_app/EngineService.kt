package com.danielbill.pi_flash_app

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.io.File
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 本地引擎前台服务：拉起 node 跑 pf-bridge.mjs，守护它（崩溃退避重启），
 * 把监听端口/口令写到 files/home/.pi-flash/bridge.json 给 Flutter 侧读。
 *
 * 引擎进程是独立子进程（不链接进 APP），pi 是 MIT，Termux 二进制各自许可——无 GPL 传染。
 */
class EngineService : Service() {
    companion object {
        private const val TAG = "pf-engine"
        const val CHANNEL_ID = "pf_engine"
        const val NOTIF_ID = 1001
        const val ACTION_START = "com.danielbill.pi_flash_app.engine.START"
        const val ACTION_STOP = "com.danielbill.pi_flash_app.engine.STOP"
        val running = AtomicBoolean(false)

        fun bridgeInfoFile(ctx: Context): File = File(RuntimeInstaller.homeDir(ctx), ".pi-flash/bridge.json")

        fun start(ctx: Context) {
            val i = Intent(ctx, EngineService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            ctx.startService(Intent(ctx, EngineService::class.java).setAction(ACTION_STOP))
        }
    }

    private var proc: Process? = null
    private var restarts = 0
    private var startedAt = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel()
        startForeground(NOTIF_ID, buildNotification("正在启动引擎…"))
        if (intent?.action == ACTION_STOP) {
            stopEngine()
            stopSelf()
            return START_NOT_STICKY
        }
        if (proc?.isAlive == true) return START_STICKY
        Thread { runEngineLoop() }.start()
        return START_STICKY
    }

    private fun runEngineLoop() {
        running.set(true)
        try {
            while (running.get()) {
                startedAt = System.currentTimeMillis()
                val rc = launchOnce()
                val uptime = System.currentTimeMillis() - startedAt
                if (!running.get()) break
                if (uptime > 10_000) restarts = 0
                val backoff = (1000L shl restarts.coerceAtMost(5)).coerceAtMost(30_000L)
                restarts++
                Log.w(TAG, "engine exited rc=$rc uptime=${uptime}ms, restart in ${backoff}ms")
                updateNotification("引擎已退出，${backoff / 1000}s 后重启")
                try { Thread.sleep(backoff) } catch (_: InterruptedException) { break }
            }
        } finally {
            running.set(false)
        }
    }

    private fun launchOnce(): Int {
        val ctx = applicationContext
        val runtime = RuntimeInstaller.runtimeDir(ctx)
        val home = RuntimeInstaller.homeDir(ctx)
        val node = RuntimeInstaller.nodeBin(ctx)
        val bridge = File(runtime, "usr/engine/pf-bridge.mjs")
        if (!node.canExecute()) {
            Log.e(TAG, "node not executable: $node")
            updateNotification("引擎运行时未安装")
            running.set(false)
            return -1
        }
        if (!bridge.exists()) {
            Log.e(TAG, "pf-bridge.mjs missing: $bridge")
            updateNotification("引擎桥接脚本缺失")
            running.set(false)
            return -2
        }
        val port = pickPort()
        val token = randomToken()
        writeBridgeInfo(port, token)
        val usr = File(runtime, "usr")
        val env = mapOf(
            "HOME" to home.path,
            "PATH" to "${File(usr, "bin")}:" + System.getenv("PATH"),
            "PREFIX" to usr.path,
            "TMPDIR" to cacheDir.path,
            "LD_PRELOAD" to "",   // 防 Termux exec 预载
            "PF_BRIDGE_PORT" to port.toString(),
            "PF_BRIDGE_TOKEN" to token,
            "PI_CODING_AGENT_DIR" to File(home, ".pi/agent").path,
            "SSL_CERT_FILE" to File(usr, "etc/tls/cert.pem").path,
            // Termux 版 git 编译死的 prefix 是 /data/data/com.termux/files/usr，装到 files/runtime/usr 后要用环境变量指回
            "GIT_EXEC_PATH" to File(usr, "libexec/git-core").path,
            "GIT_TEMPLATE_DIR" to File(usr, "share/git-core/templates").path,
            "GIT_SSL_CAINFO" to File(usr, "etc/tls/cert.pem").path,
            "OPENSSL_CONF" to File(usr, "etc/tls/openssl.cnf").path,
        )
        val pb = ProcessBuilder(node.path, bridge.path)
            .directory(home)
            .redirectErrorStream(true)
        for ((k, v) in env) pb.environment()[k] = v
        pb.environment().remove("LD_LIBRARY_PATH")
        val log = File(ctx.filesDir, "engine.log")
        val p = pb.start()
        proc = p
        updateNotification("引擎运行中 · $port")
        Thread {
            runCatching {
                java.io.FileOutputStream(log, true).use { sink ->
                    p.inputStream.use { it.copyTo(sink) }
                }
            }
        }.apply { name = "pf-engine-log"; isDaemon = true }.start()
        return runCatching { p.waitFor() }.getOrElse { -99 }
    }

    private fun pickPort(): Int =
        ServerSocket(0).use { it.localPort }

    private fun randomToken(): String {
        val b = ByteArray(24)
        java.security.SecureRandom().nextBytes(b)
        return android.util.Base64.encodeToString(b, android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING)
    }

    private fun writeBridgeInfo(port: Int, token: String) {
        val f = bridgeInfoFile(this)
        f.parentFile?.mkdirs()
        f.writeText("""{"port":$port,"token":"$token","pid":0}""")
    }

    private fun stopEngine() {
        running.set(false)
        proc?.let { p ->
            runCatching { p.destroy() }
            runCatching { p.waitFor(5, java.util.concurrent.TimeUnit.SECONDS) }
            if (p.isAlive) runCatching { p.destroyForcibly() }
        }
        proc = null
    }

    override fun onDestroy() {
        stopEngine()
        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CHANNEL_ID, "本地引擎", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Pi-Flash 本地引擎运行状态"
                setShowBadge(false)
            }
            getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        val pi = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL_ID) else Notification.Builder(this)
        b.setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Pi-Flash")
            .setContentText(text)
            .setContentIntent(pi)
            .setOngoing(true)
        return b.build()
    }

    private fun updateNotification(text: String) {
        runCatching { getSystemService(NotificationManager::class.java).notify(NOTIF_ID, buildNotification(text)) }
    }
}
