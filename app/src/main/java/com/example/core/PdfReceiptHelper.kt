package com.example.core

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.widget.Toast
import androidx.core.content.FileProvider
import com.example.data.CanteenOrder
import com.example.ui.screens.LocalPosInvoice
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Generates crisp, offline A5-sized PDF receipts using Android's built-in PdfDocument
 * and shares them in one click to WhatsApp (or system share sheet if WhatsApp isn't installed).
 */
object PdfReceiptHelper {

    private const val PAGE_WIDTH = 420
    private const val PAGE_HEIGHT = 640
    private const val MARGIN = 28f

    fun sendOrderReceiptViaWhatsApp(context: Context, order: CanteenOrder) {
        runCatching {
            val file = generateOrderPdf(context, order)
            val message = buildString {
                append("*SU Smart Canteen — Digital Receipt*\n")
                append("Token: *${order.tokenCode}* (PIN: ${order.pickupPin})\n")
                if (order.studentName.isNotBlank()) append("Customer: ${order.studentName}\n")
                append("Pickup Slot: ${order.slotLabel}\n")
                append("Items: ${order.itemsSummary}\n")
                append("Total Paid: *₹${order.totalAmountInr}*\n")
                append("Status: ${order.parsedOrderStatus().name}")
                if (order.trackingLink.isNotBlank()) {
                    append("\nTrack: ${order.trackingLink}")
                }
            }
            sharePdfToWhatsApp(context, file, message, order.mobileNumber)
        }.onFailure {
            Toast.makeText(context, "Could not create PDF receipt: ${it.message}", Toast.LENGTH_SHORT).show()
        }
    }

    fun sendPosInvoiceViaWhatsApp(context: Context, invoice: LocalPosInvoice) {
        runCatching {
            val file = generatePosInvoicePdf(context, invoice)
            val totalRupees = formatPaise(invoice.totalPaise)
            val message = buildString {
                append("*SU Smart Canteen — POS Receipt*\n")
                append("Invoice: *${invoice.invoiceNo}*\n")
                append("Customer: ${invoice.customerName} (${invoice.paymentMode})\n")
                append("Items: ${invoice.summary}\n")
                append("Total: *$totalRupees* (${invoice.taxMode})")
            }
            sharePdfToWhatsApp(context, file, message)
        }.onFailure {
            Toast.makeText(context, "Could not create POS PDF receipt: ${it.message}", Toast.LENGTH_SHORT).show()
        }
    }

    fun generateOrderPdf(context: Context, order: CanteenOrder): File {
        val rows = listOf(
            "Token Code" to order.tokenCode,
            "Pickup PIN" to order.pickupPin,
            "Customer" to order.studentName.ifBlank { order.parsedCustomerType().displayLabel },
            "Department" to order.department.ifBlank { "Campus" },
            "Pickup Slot" to order.slotLabel,
            "Payment" to if (order.merchantConfirmed) "UPI (Confirmed)" else "UPI (${order.parsedPaymentState().name})",
            "Order Status" to order.parsedOrderStatus().name.replace("_", " "),
        )
        return renderReceiptPdf(
            context = context,
            fileName = "SmartCanteen-Receipt-${sanitizeFileToken(order.tokenCode)}.pdf",
            subtitle = "Official Digital Order Receipt",
            rows = rows,
            itemsSummary = order.itemsSummary,
            totalLabel = "Total Paid",
            totalValue = "₹${order.totalAmountInr}",
            footerNote = order.trackingLink.takeIf { it.isNotBlank() }?.let { "Track live: $it" }
                ?: "Show token ${order.tokenCode} at the counter for pickup.",
        )
    }

    fun generatePosInvoicePdf(context: Context, invoice: LocalPosInvoice): File {
        val rows = listOf(
            "Invoice No" to invoice.invoiceNo,
            "Customer" to invoice.customerName,
            "Payment Mode" to invoice.paymentMode,
            "Tax Mode" to invoice.taxMode,
            "Taxable Value" to formatPaise(invoice.taxablePaise),
            "CGST" to formatPaise(invoice.cgstPaise),
            "SGST" to formatPaise(invoice.sgstPaise),
        )
        return renderReceiptPdf(
            context = context,
            fileName = "SmartCanteen-POS-${sanitizeFileToken(invoice.invoiceNo)}.pdf",
            subtitle = "Counter POS Tax Invoice",
            rows = rows,
            itemsSummary = invoice.summary,
            totalLabel = "Grand Total",
            totalValue = formatPaise(invoice.totalPaise),
            footerNote = "Thank you for dining at Swaminarayan University Smart Canteen.",
        )
    }

    private fun renderReceiptPdf(
        context: Context,
        fileName: String,
        subtitle: String,
        rows: List<Pair<String, String>>,
        itemsSummary: String,
        totalLabel: String,
        totalValue: String,
        footerNote: String,
    ): File {
        val doc = PdfDocument()
        val pageInfo = PdfDocument.PageInfo.Builder(PAGE_WIDTH, PAGE_HEIGHT, 1).create()
        val page = doc.startPage(pageInfo)
        val canvas: Canvas = page.canvas

        val forestColor = Color.rgb(21, 63, 50)
        val inkColor = Color.rgb(23, 35, 31)
        val mutedColor = Color.rgb(92, 108, 102)
        val borderColor = Color.rgb(215, 224, 220)
        val bgAccent = Color.rgb(245, 248, 246)

        val headerBgPaint = Paint().apply { color = forestColor }
        canvas.drawRect(0f, 0f, PAGE_WIDTH.toFloat(), 86f, headerBgPaint)

        val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 15f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val subtitlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(209, 250, 229)
            textSize = 10.5f
        }
        canvas.drawText("SWAMINARAYAN UNIVERSITY", MARGIN, 34f, titlePaint)
        canvas.drawText("Smart Canteen · $subtitle", MARGIN, 56f, subtitlePaint)

        var y = 114f
        val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = mutedColor
            textSize = 10.5f
        }
        val valuePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = inkColor
            textSize = 10.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            textAlign = Paint.Align.RIGHT
        }
        val linePaint = Paint().apply {
            color = borderColor
            strokeWidth = 1f
        }

        rows.forEach { (label, value) ->
            canvas.drawText(label, MARGIN, y, labelPaint)
            canvas.drawText(value.take(36), PAGE_WIDTH - MARGIN, y, valuePaint)
            y += 22f
        }

        canvas.drawLine(MARGIN, y, PAGE_WIDTH - MARGIN, y, linePaint)
        y += 20f

        val sectionPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = forestColor
            textSize = 11f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        canvas.drawText("ITEMS ORDERED", MARGIN, y, sectionPaint)
        y += 18f

        val bodyPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = inkColor
            textSize = 10.5f
        }
        for (line in wrapText(itemsSummary.ifBlank { "Canteen Order" }, bodyPaint, PAGE_WIDTH - MARGIN * 2)) {
            if (y > PAGE_HEIGHT - 135f) break
            canvas.drawText(line, MARGIN, y, bodyPaint)
            y += 16f
        }

        y += 8f
        val totalBoxPaint = Paint().apply { color = bgAccent }
        canvas.drawRect(MARGIN, y, PAGE_WIDTH - MARGIN, y + 44f, totalBoxPaint)
        val totalLabelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = forestColor
            textSize = 13f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val totalValPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = forestColor
            textSize = 16f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText(totalLabel, MARGIN + 12f, y + 27f, totalLabelPaint)
        canvas.drawText(totalValue, PAGE_WIDTH - MARGIN - 12f, y + 28f, totalValPaint)

        val timestamp = SimpleDateFormat("dd MMM yyyy, hh:mm a", Locale.getDefault()).format(Date())
        val footerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = mutedColor
            textSize = 9f
        }
        canvas.drawText(footerNote.take(64), MARGIN, PAGE_HEIGHT - 44f, footerPaint)
        canvas.drawText("Generated: $timestamp", MARGIN, PAGE_HEIGHT - 26f, footerPaint)

        doc.finishPage(page)

        val dir = File(context.cacheDir, "receipts").apply { mkdirs() }
        val outFile = File(dir, fileName)
        FileOutputStream(outFile).use { fos ->
            doc.writeTo(fos)
        }
        doc.close()
        return outFile
    }

    private fun sharePdfToWhatsApp(
        context: Context,
        pdfFile: File,
        shareText: String,
        rawPhone: String = "",
    ) {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            pdfFile,
        )
        val pm = context.packageManager
        val whatsappPkg = listOf("com.whatsapp", "com.whatsapp.w4b").firstOrNull { pkg ->
            isPackageInstalled(pm, pkg)
        }

        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "application/pdf"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_TEXT, shareText)
            putExtra(Intent.EXTRA_SUBJECT, "SU Smart Canteen PDF Receipt")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val normalizedDigits = normalizeIndianPhone(rawPhone)
            if (normalizedDigits != null) {
                putExtra("jid", "$normalizedDigits@s.whatsapp.net")
            }
            if (whatsappPkg != null) {
                setPackage(whatsappPkg)
            }
        }

        if (whatsappPkg != null) {
            context.startActivity(intent)
        } else {
            context.startActivity(Intent.createChooser(intent, "Send PDF Receipt via WhatsApp"))
        }
    }

    private fun isPackageInstalled(pm: PackageManager, packageName: String): Boolean =
        runCatching {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(packageName, 0)
            true
        }.getOrDefault(false)

    private fun normalizeIndianPhone(raw: String): String? {
        val digits = raw.filter(Char::isDigit)
        return when {
            digits.length == 10 -> "91$digits"
            digits.length == 12 && digits.startsWith("91") -> digits
            digits.length in 11..15 -> digits
            else -> null
        }
    }

    private fun wrapText(text: String, paint: Paint, maxWidth: Float): List<String> {
        val words = text.split(Regex("\\s+")).filter { it.isNotBlank() }
        if (words.isEmpty()) return emptyList()
        val lines = mutableListOf<String>()
        var current = StringBuilder()
        for (word in words) {
            val candidate = if (current.isEmpty()) word else "$current $word"
            if (paint.measureText(candidate) <= maxWidth) {
                current = StringBuilder(candidate)
            } else {
                if (current.isNotEmpty()) lines.add(current.toString())
                current = StringBuilder(word)
            }
        }
        if (current.isNotEmpty()) lines.add(current.toString())
        return lines
    }

    private fun formatPaise(paise: Long): String {
        val rupees = paise / 100
        val frac = kotlin.math.abs(paise % 100)
        return "₹$rupees.${frac.toString().padStart(2, '0')}"
    }

    private fun sanitizeFileToken(token: String): String =
        token.replace(Regex("[^A-Za-z0-9_-]"), "_").ifBlank { "RECEIPT" }
}
