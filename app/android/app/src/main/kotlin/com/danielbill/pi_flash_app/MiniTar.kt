package com.danielbill.pi_flash_app

import java.io.EOFException
import java.io.File
import java.io.InputStream

/**
 * 极简 tar 读取（ustar + GNU longname 兼容），只为解 runtime.bin。
 * Android 没有 commons-compress，也不引第三方库；tar 512 字节头格式足够简单。
 * 支持：普通文件、目录、符号链接、硬链接、PAX/GNU longname。
 */
class MiniTar(private val input: InputStream) {
    data class Entry(
        val name: String,
        val size: Long,
        val mode: Int,
        val type: Char,
        val linkName: String,
    ) {
        val isDirectory get() = type == '5' || name.endsWith("/")
        val isSymbolicLink get() = type == '2'
        val isHardLink get() = type == '1'
    }

    private var pendingLongName: String? = null
    private var consumedInEntry = 0L
    private var current: Entry? = null

    /** 读下一个条目；流结束时返回 null。调用方读完内容后要调 closeEntry()。 */
    fun nextEntry(): Entry? {
        closeEntry()
        while (true) {
            val header = ByteArray(512)
            if (!readFully(header)) return null
            if (header.all { it == 0.toByte() }) return null  // 两个连续零块 = 结束
            val name = str(header, 0, 100)
            val mode = oct(header, 100, 8).toInt()
            val size = oct(header, 124, 12)
            val type = header[156].let { if (it == 0.toByte()) '0' else it.toInt().toChar() }
            val linkName = str(header, 157, 100)
            val magic = str(header, 257, 6)
            var fullName = name
            if (magic.startsWith("ustar")) {
                val prefix = str(header, 345, 155)
                if (prefix.isNotEmpty()) fullName = "$prefix/$name"
            }
            val e = Entry(fullName, size, mode, type, linkName)
            when (type) {
                'L' -> { // GNU longname：读完 body + 自己跳 512 对齐（此时 current 未设，不能走 closeEntry）
                    pendingLongName = readBody(size).toString(Charsets.UTF_8).trimEnd('\u0000')
                    skipPadding(size)
                    continue
                }
                'x' -> { // PAX 扩展头：只取 path=（Python tarfile 默认 PAX，长名走这里；丢了就截成 100 字节）
                    val body = readBody(size).toString(Charsets.UTF_8)
                    skipPadding(size)
                    Regex("(?m)^\\d+ path=(.*)$").find(body)?.let { pendingLongName = it.groupValues[1].trimEnd('\n') }
                    continue
                }
                'g' -> { // PAX 全局头：忽略，自己跳 padding
                    skipBody(size)
                    skipPadding(size)
                    continue
                }
            }
            pendingLongName?.let { e.copy(name = it) }
            val finalName = pendingLongName ?: fullName
            pendingLongName = null
            current = e.copy(name = finalName)
            consumedInEntry = 0
            return current
        }
    }

    /** 跳过 size 之后的 512 对齐填充。 */
    private fun skipPadding(size: Long) {
        val pad = ((size + 511) / 512 * 512 - size).toInt()
        if (pad > 0) {
            val junk = ByteArray(pad)
            readFully(junk)
        }
    }

    /** 读完当前条目剩余字节并对齐到 512。 */
    fun closeEntry() {
        val e = current ?: return
        var remaining = e.size - consumedInEntry
        while (remaining > 0) {
            val skipped = input.skip(remaining)
            if (skipped <= 0) throw EOFException("truncated tar entry ${e.name}")
            remaining -= skipped
        }
        val pad = ((e.size + 511) / 512 * 512 - e.size).toInt()
        if (pad > 0) {
            val junk = ByteArray(pad)
            readFully(junk)
        }
        current = null
    }

    /** 把当前条目内容写到 out。 */
    fun copyTo(out: java.io.OutputStream) {
        val e = current ?: throw IllegalStateException("no entry")
        val buf = ByteArray(1 shl 16)
        var remaining = e.size
        while (remaining > 0) {
            val n = input.read(buf, 0, minOf(buf.size.toLong(), remaining).toInt())
            if (n < 0) throw EOFException("truncated ${e.name}")
            out.write(buf, 0, n)
            remaining -= n
            consumedInEntry += n
        }
    }

    private fun readBody(size: Long): ByteArray {
        val buf = ByteArray(size.toInt())
        readFully(buf)
        return buf
    }

    private fun skipBody(size: Long) {
        var remaining = size
        while (remaining > 0) {
            val s = input.skip(remaining)
            if (s <= 0) throw EOFException("truncated")
            remaining -= s
        }
        val pad = ((size + 511) / 512 * 512 - size).toInt()
        if (pad > 0) readFully(ByteArray(pad))
    }

    private fun readFully(b: ByteArray): Boolean {
        var off = 0
        while (off < b.size) {
            val n = input.read(b, off, b.size - off)
            if (n < 0) return off != 0 && off == b.size
            off += n
        }
        return true
    }

    private fun str(b: ByteArray, off: Int, len: Int): String {
        var end = off
        while (end < off + len && b[end] != 0.toByte()) end++
        return String(b, off, end - off, Charsets.UTF_8)
    }

    private fun oct(b: ByteArray, off: Int, len: Int): Long {
        var s = str(b, off, len).trim()
        if (s.isEmpty()) return 0
        // GNU base-256
        if (b[off] == 0.toByte().let { (-128).toByte() } || b[off] == (-128).toByte()) {
            var v = 0L
            for (i in 1 until len) v = (v shl 8) or (b[off + i].toLong() and 0xff)
            return v
        }
        if (s.endsWith(" ")) s = s.dropLast(1)
        return s.toLongOrNull(8) ?: 0L
    }
}
