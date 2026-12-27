package com.danielbill.pi_flash_app

import android.content.Context
import android.util.Log
import java.io.File
import java.security.MessageDigest

/**
 * 首启把 assets/runtime.bin（gzip tar）解压到 files/runtime/。
 *
 * - sha256 与 assets/payload.sha256 一致且已解压 → 跳过
 * - 不一致 → 解压到 files/runtime.new/ 再原子改名交换，失败保留上一版
 * - tar 里的 symlink 必须保留（Termux .so 大量是链接），Android 的 Os.symlink 可用
 */
object RuntimeInstaller {
    private const val TAG = "pf-runtime"
    private const val ASSET = "runtime.bin"
    private const val SHA_ASSET = "payload.sha256"

    sealed class State {
        data object Ready : State()
        data class Installing(val progress: Float) : State()
        data class Failed(val message: String) : State()
    }

    fun runtimeDir(ctx: Context): File = File(ctx.filesDir, "runtime")
    fun homeDir(ctx: Context): File = File(ctx.filesDir, "home")
    fun nodeBin(ctx: Context): File = File(runtimeDir(ctx), "usr/bin/node")

    fun isInstalled(ctx: Context): Boolean {
        val marker = File(runtimeDir(ctx), ".installed")
        return marker.exists() && nodeBin(ctx).canExecute()
    }

    /** 返回 sha256（hex）或 null（无资产）。 */
    fun assetSha(ctx: Context): String? = runCatching {
        ctx.assets.open(SHA_ASSET).bufferedReader().use { it.readText().trim().split(Regex("\\s+")).first() }
    }.getOrNull()

    fun assetBytes(ctx: Context): Long = runCatching {
        val fd = ctx.assets.openFd(ASSET)
        fd.use { it.length }
    }.getOrElse { -1L }

    /** 阻塞解压；在后台线程调用。 */
    fun install(ctx: Context, onProgress: (Float) -> Unit = {}): Result<File> {
        val target = runtimeDir(ctx)
        val staging = File(ctx.filesDir, "runtime.new")
        staging.deleteRecursively()
        staging.mkdirs()
        val home = homeDir(ctx)
        home.mkdirs()
        try {
            val expected = assetSha(ctx)
            val total = assetBytes(ctx).coerceAtLeast(1L)
            // 原样流（APK 内 STORED）：copyTarStream 算 sha 后落 tmp，再由 extractGzipTar 解 gzip+tar
            ctx.assets.open(ASSET).use { raw ->
                copyTarStream(raw, staging, expected, total, onProgress)
            }
            // 可执行位：tar 已带 mode，但 Android 文件系统会保留；双保险
            File(staging, "usr/bin/node").setExecutable(true, false)
            File(staging, "usr/bin").listFiles()?.forEach { it.setExecutable(true, false) }
            // 原子交换：旧的 → runtime.old，新的 → runtime，删 old
            val old = File(ctx.filesDir, "runtime.old")
            old.deleteRecursively()
            if (target.exists() && !target.renameTo(old)) {
                error("cannot move old runtime aside")
            }
            if (!staging.renameTo(target)) {
                old.renameTo(target)
                error("cannot swap runtime into place")
            }
            old.deleteRecursively()
            File(target, ".installed").writeText(expected ?: "")
            Log.i(TAG, "runtime installed at $target")
            return Result.success(target)
        } catch (e: Exception) {
            Log.e(TAG, "install failed", e)
            staging.deleteRecursively()
            return Result.failure(e)
        }
    }

    private fun copyTarStream(
        input: java.io.InputStream,
        dest: File,
        expectedSha: String?,
        total: Long,
        onProgress: (Float) -> Unit,
    ) {
        // 先算 sha256 再解 tar：需要能回读 → 写到临时文件再解析（runtime.bin ~70MB，可接受）
        val tmp = File(dest.parentFile, "runtime.bin.tmp")
        val sha = MessageDigest.getInstance("SHA-256")
        var read = 0L
        tmp.outputStream().use { out ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                sha.update(buf, 0, n)
                out.write(buf, 0, n)
                read += n
                onProgress((read.toFloat() / total).coerceIn(0f, 0.5f))
            }
        }
        val got = sha.digest().joinToString("") { "%02x".format(it) }
        if (expectedSha != null && !got.startsWith(expectedSha)) {
            tmp.delete()
            error("runtime.bin sha256 mismatch: got $got expected $expectedSha")
        }
        extractGzipTar(tmp, dest) { f -> onProgress(0.5f + f * 0.5f) }
        tmp.delete()
    }

    private fun extractGzipTar(file: File, dest: File, onProgress: (Float) -> Unit) {
        val size = file.length().coerceAtLeast(1L)
        class CountingStream(val inner: java.io.InputStream) : java.io.InputStream() {
            var consumed = 0L
            override fun read(): Int = inner.read().also { if (it >= 0) consumed++ }
            override fun read(b: ByteArray, o: Int, l: Int): Int = inner.read(b, o, l).also { if (it > 0) consumed += it }
            override fun close() = inner.close()
        }
        java.util.zip.GZIPInputStream(file.inputStream().buffered(1 shl 16)).use { gz ->
            val counting = CountingStream(gz)
            val tar = MiniTar(counting)
            while (true) {
                val e = tar.nextEntry() ?: break
                val name = e.name.removePrefix("./")
                if (name.isBlank() || name.split('/').any { it == ".." }) { tar.closeEntry(); continue }
                val out = File(dest, name)
                when {
                    e.isDirectory -> out.mkdirs()
                    e.isSymbolicLink -> {
                        out.parentFile?.mkdirs()
                        out.delete()
                        android.system.Os.symlink(e.linkName, out.path)
                    }
                    e.isHardLink -> {
                        out.parentFile?.mkdirs()
                        out.delete()
                        val src = File(dest, e.linkName.removePrefix("./"))
                        if (src.exists()) android.system.Os.link(src.path, out.path)
                    }
                    else -> {
                        out.parentFile?.mkdirs()
                        out.outputStream().use { tar.copyTo(it) }
                        out.setExecutable((e.mode and 0b100_000_000) != 0 || (e.mode and 0b111) != 0, false)
                    }
                }
                tar.closeEntry()
                onProgress(counting.consumed.toFloat() / size)
            }
        }
    }
}
