package com.sysutils.device_monitor

import android.media.MediaDataSource
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.LinkedHashMap
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Streams a DMV1 chunked AES-256-GCM encrypted video directly into Android's MediaPlayer
 * without ever writing decrypted bytes to disk or opening a network socket.
 * Uses a 4-chunk in-memory LRU cache for smooth scrubbing and playback.
 */
class ChunkedEncryptedMediaDataSource(
    encryptedFile: File,
    private val keyBytes: ByteArray
) : MediaDataSource() {

    private val raf = RandomAccessFile(encryptedFile, "r")
    private val chunkPlaintextSize: Int
    private val totalPlaintextSize: Long
    private val keySpec = SecretKeySpec(keyBytes, "AES")

    private val chunkCache = object : LinkedHashMap<Long, ByteArray>(4, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ByteArray>?): Boolean {
            if (size > 4) {
                eldest?.value?.fill(0)
                return true
            }
            return false
        }
    }

    init {
        val header = ByteArray(16)
        raf.seek(0)
        raf.readFully(header)
        val bb = ByteBuffer.wrap(header)
        val magic = ByteArray(4)
        bb.get(magic)
        if (String(magic) != "DMV1") {
            raf.close()
            throw IllegalArgumentException("Invalid DMV1 header")
        }
        chunkPlaintextSize = bb.int
        totalPlaintextSize = bb.long
    }

    override fun getSize(): Long = totalPlaintextSize

    @Synchronized
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position >= totalPlaintextSize) return -1
        val toRead = minOf(size.toLong(), totalPlaintextSize - position).toInt()
        if (toRead <= 0) return 0

        var bytesCopied = 0
        var currentPos = position

        while (bytesCopied < toRead) {
            val chunkIndex = currentPos / chunkPlaintextSize
            val offsetInChunk = (currentPos % chunkPlaintextSize).toInt()
            val plainChunk = getOrDecryptChunk(chunkIndex)

            val availableInChunk = plainChunk.size - offsetInChunk
            if (availableInChunk <= 0) break

            val copyLen = minOf(toRead - bytesCopied, availableInChunk)
            System.arraycopy(plainChunk, offsetInChunk, buffer, offset + bytesCopied, copyLen)
            bytesCopied += copyLen
            currentPos += copyLen
        }

        return bytesCopied
    }

    private fun getOrDecryptChunk(chunkIndex: Long): ByteArray {
        chunkCache[chunkIndex]?.let { return it }

        val chunkOffsetInFile = 16L + chunkIndex * (12L + chunkPlaintextSize + 16L)
        val expectedPlainLen = minOf(
            chunkPlaintextSize.toLong(),
            totalPlaintextSize - chunkIndex * chunkPlaintextSize
        ).toInt()

        val nonce = ByteArray(12)
        val cipherAndTag = ByteArray(expectedPlainLen + 16)

        raf.seek(chunkOffsetInFile)
        raf.readFully(nonce)
        raf.readFully(cipherAndTag)

        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, keySpec, GCMParameterSpec(128, nonce))
        val plain = cipher.doFinal(cipherAndTag)

        chunkCache[chunkIndex] = plain
        return plain
    }

    @Synchronized
    override fun close() {
        for (buf in chunkCache.values) {
            buf.fill(0)
        }
        chunkCache.clear()
        keyBytes.fill(0)
        raf.close()
    }
}
