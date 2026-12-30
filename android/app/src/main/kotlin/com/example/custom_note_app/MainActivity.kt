package com.example.custom_note_app

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.custom_note_app/native_tools"
    private val audioPermRequestCode = 7401

    private var recorder: MediaRecorder? = null
    private var recordStartMs: Long = 0L
    private var player: MediaPlayer? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingRecordPath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "renderPdfPages" -> {
                        val pdfPath = call.argument<String>("pdfPath")
                        val outDir = call.argument<String>("outputDir")
                        val maxPages = call.argument<Int>("maxPages")
                        if (pdfPath == null || outDir == null) {
                            result.error("ARG_ERROR", "Missing pdfPath or outputDir", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val paths = renderPdfToPngs(pdfPath, outDir, maxPages)
                                runOnUiThread { result.success(paths) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("PDF_ERROR", e.message, null)
                                }
                            }
                        }.start()
                    }
                    "startAudioRecording" -> {
                        val path = call.argument<String>("outputPath")
                        if (path == null) {
                            result.error("ARG_ERROR", "Missing outputPath", null)
                            return@setMethodCallHandler
                        }
                        if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.RECORD_AUDIO
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingPermResult = result
                            pendingRecordPath = path
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                audioPermRequestCode
                            )
                        } else {
                            startRecordingInternal(path, result)
                        }
                    }
                    "stopAudioRecording" -> {
                        try {
                            recorder?.apply {
                                stop()
                                release()
                            }
                            recorder = null
                            val duration = (System.currentTimeMillis() - recordStartMs).coerceAtLeast(0L)
                            result.success(duration.toInt())
                        } catch (e: Exception) {
                            recorder?.release()
                            recorder = null
                            result.error("REC_STOP_ERR", e.message, null)
                        }
                    }
                    "playAudio" -> {
                        val path = call.argument<String>("path")
                        val seekMs = call.argument<Int>("seekMs") ?: 0
                        if (path == null) {
                            result.error("ARG_ERROR", "Missing path", null)
                            return@setMethodCallHandler
                        }
                        try {
                            player?.release()
                            player = MediaPlayer().apply {
                                setDataSource(path)
                                prepare()
                                if (seekMs > 0) seekTo(seekMs)
                                start()
                            }
                            result.success(player?.duration ?: 0)
                        } catch (e: Exception) {
                            result.error("PLAY_ERR", e.message, null)
                        }
                    }
                    "pauseAudio" -> {
                        player?.let { if (it.isPlaying) it.pause() }
                        result.success(player?.currentPosition ?: 0)
                    }
                    "stopAudio" -> {
                        player?.release()
                        player = null
                        result.success(true)
                    }
                    "getAudioStatus" -> {
                        val p = player
                        result.success(
                            mapOf(
                                "playing" to (p?.isPlaying ?: false),
                                "positionMs" to (p?.currentPosition ?: 0),
                                "durationMs" to (p?.duration ?: 0)
                            )
                        )
                    }
                    "imagesToPdf" -> {
                        val imagePaths = call.argument<List<String>>("imagePaths")
                        val outPath = call.argument<String>("outputPath")
                        if (imagePaths == null || outPath == null) {
                            result.error("ARG_ERROR", "Missing imagePaths or outputPath", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                createPdfFromImages(imagePaths, outPath)
                                runOnUiThread { result.success(outPath) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("PDF_EXPORT_ERR", e.message, null)
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startRecordingInternal(path: String, result: MethodChannel.Result) {
        try {
            File(path).parentFile?.mkdirs()
            recorder?.release()
            val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            mr.apply {
                setAudioSource(MediaRecorder.AudioSource.MIC)
                setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                setAudioEncodingBitRate(128000)
                setAudioSamplingRate(44100)
                setOutputFile(path)
                prepare()
                start()
            }
            recorder = mr
            recordStartMs = System.currentTimeMillis()
            result.success(true)
        } catch (e: Exception) {
            recorder?.release()
            recorder = null
            result.error("REC_ERR", e.message, null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == audioPermRequestCode) {
            val res = pendingPermResult
            val path = pendingRecordPath
            pendingPermResult = null
            pendingRecordPath = null
            if (res != null && path != null) {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    startRecordingInternal(path, res)
                } else {
                    res.error("PERM_DENIED", "Microphone permission denied", null)
                }
            }
        }
    }

    private fun renderPdfToPngs(
        pdfPath: String,
        outputDirPath: String,
        requestedMaxPages: Int? = null
    ): List<String> {
        val outDir = File(outputDirPath)
        outDir.mkdirs()
        val pdfFile = File(pdfPath)
        val pfd = ParcelFileDescriptor.open(pdfFile, ParcelFileDescriptor.MODE_READ_ONLY)
        val renderer = PdfRenderer(pfd)
        val paths = mutableListOf<String>()
        try {
            val pageLimit = if (requestedMaxPages != null && requestedMaxPages > 0) {
                renderer.pageCount.coerceAtMost(requestedMaxPages)
            } else {
                renderer.pageCount
            }
            for (i in 0 until pageLimit) {
                val page = renderer.openPage(i)
                val targetWidth = (page.width * 2).coerceIn(720, 1600)
                val targetHeight = ((page.height.toDouble() / page.width.coerceAtLeast(1)) * targetWidth).toInt().coerceAtLeast(100)
                val bitmap = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                canvas.drawColor(Color.WHITE)
                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                page.close()

                val outFile = File(outDir, "pdf_${System.currentTimeMillis()}_$i.png")
                FileOutputStream(outFile).use { fos ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 95, fos)
                }
                bitmap.recycle()
                paths.add(outFile.absolutePath)
            }
        } finally {
            renderer.close()
            pfd.close()
        }
        return paths
    }

    private fun createPdfFromImages(imagePaths: List<String>, outputPath: String) {
        val doc = PdfDocument()
        try {
            for ((index, imgPath) in imagePaths.withIndex()) {
                val bmp = BitmapFactory.decodeFile(imgPath) ?: continue
                val pageInfo = PdfDocument.PageInfo.Builder(
                    bmp.width.coerceAtLeast(100),
                    bmp.height.coerceAtLeast(100),
                    index + 1
                ).create()
                val page = doc.startPage(pageInfo)
                page.canvas.drawBitmap(bmp, 0f, 0f, null)
                doc.finishPage(page)
                bmp.recycle()
            }
            val outFile = File(outputPath)
            outFile.parentFile?.mkdirs()
            FileOutputStream(outFile).use { fos ->
                doc.writeTo(fos)
            }
        } finally {
            doc.close()
        }
    }

    override fun onDestroy() {
        recorder?.release()
        recorder = null
        player?.release()
        player = null
        super.onDestroy()
    }
}
