package com.sysutils.device_monitor

import android.app.Activity
import android.graphics.Color
import android.media.MediaPlayer
import android.os.Bundle
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.SeekBar
import android.widget.TextView
import android.widget.LinearLayout
import android.os.Handler
import android.os.Looper
import java.io.File

class SecureVideoActivity : Activity(), SurfaceHolder.Callback {

    private var mediaPlayer: MediaPlayer? = null
    private var dataSource: ChunkedEncryptedMediaDataSource? = null
    private lateinit var surfaceView: SurfaceView
    private lateinit var seekBar: SeekBar
    private lateinit var playPauseBtn: ImageButton
    private lateinit var timeText: TextView
    private val handler = Handler(Looper.getMainLooper())
    private var isUserSeeking = false

    private val updateRunnable = object : Runnable {
        override fun run() {
            val mp = mediaPlayer
            if (mp != null && !isUserSeeking) {
                try {
                    val pos = mp.currentPosition
                    val dur = mp.duration
                    if (dur > 0) {
                        seekBar.max = dur
                        seekBar.progress = pos
                        timeText.text = "${formatMs(pos)} / ${formatMs(dur)}"
                    }
                } catch (_: Exception) {}
            }
            handler.postDelayed(this, 400)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        surfaceView = SurfaceView(this)
        surfaceView.holder.addCallback(this)
        root.addView(
            surfaceView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER
            )
        )

        // Top close bar
        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setBackgroundColor(Color.argb(120, 0, 0, 0))
            setColorFilter(Color.WHITE)
            setOnClickListener { finish() }
        }
        root.addView(
            closeBtn,
            FrameLayout.LayoutParams(120, 120, Gravity.TOP or Gravity.END).apply {
                setMargins(24, 48, 24, 24)
            }
        )

        // Bottom controls
        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.argb(160, 0, 0, 0))
            setPadding(24, 16, 24, 24)
        }

        playPauseBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_media_pause)
            setBackgroundColor(Color.TRANSPARENT)
            setColorFilter(Color.WHITE)
            setOnClickListener {
                val mp = mediaPlayer ?: return@setOnClickListener
                if (mp.isPlaying) {
                    mp.pause()
                    setImageResource(android.R.drawable.ic_media_play)
                } else {
                    mp.start()
                    setImageResource(android.R.drawable.ic_media_pause)
                }
            }
        }

        seekBar = SeekBar(this).apply {
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser) {
                        timeText.text = "${formatMs(progress)} / ${formatMs(sb?.max ?: 0)}"
                    }
                }
                override fun onStartTrackingTouch(sb: SeekBar?) { isUserSeeking = true }
                override fun onStopTrackingTouch(sb: SeekBar?) {
                    isUserSeeking = false
                    sb?.let { mediaPlayer?.seekTo(it.progress) }
                }
            })
        }

        timeText = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 12f
            text = "00:00 / 00:00"
        }

        controls.addView(playPauseBtn, LinearLayout.LayoutParams(100, 100))
        controls.addView(seekBar, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        controls.addView(timeText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        root.addView(
            controls,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
        )

        setContentView(root)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        val path = intent.getStringExtra("path") ?: return finish()
        val key = intent.getByteArrayExtra("key") ?: return finish()

        try {
            val ds = ChunkedEncryptedMediaDataSource(File(path), key)
            dataSource = ds
            mediaPlayer = MediaPlayer().apply {
                setDataSource(ds)
                setDisplay(holder)
                setOnPreparedListener { mp ->
                    mp.start()
                    handler.post(updateRunnable)
                }
                setOnCompletionListener {
                    playPauseBtn.setImageResource(android.R.drawable.ic_media_play)
                }
                prepareAsync()
            }
        } catch (_: Exception) {
            finish()
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        releasePlayer()
    }

    override fun onPause() {
        super.onPause()
        // Immediately close secure video when backgrounded or screen locked
        finish()
    }

    override fun onDestroy() {
        releasePlayer()
        super.onDestroy()
    }

    private fun releasePlayer() {
        handler.removeCallbacks(updateRunnable)
        try {
            mediaPlayer?.stop()
            mediaPlayer?.release()
        } catch (_: Exception) {}
        mediaPlayer = null
        try {
            dataSource?.close()
        } catch (_: Exception) {}
        dataSource = null
    }

    private fun formatMs(ms: Int): String {
        val totalSec = ms / 1000
        val mins = totalSec / 60
        val secs = totalSec % 60
        return String.format("%02d:%02d", mins, secs)
    }
}
