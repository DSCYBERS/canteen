import type { TrackedOrder } from '../types/canteen';

export interface PdfReceiptInput {
  fileName: string;
  title: string;
  subtitle: string;
  rows: Array<[string, string]>;
  itemsSummary: string;
  totalLabel: string;
  totalValue: string;
  footerNote: string;
}

function escapePdfText(value: string): string {
  // Normalize to printable ASCII for standard Type1 Helvetica without glyph corruption
  const ascii = value
    .replace(/₹/g, 'Rs. ')
    .replace(/[•·]/g, '-')
    .replace(/[—–]/g, '-')
    .replace(/[^\x20-\x7E]/g, ' ');
  return ascii.replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');
}

function wrapLine(text: string, maxChars: number): string[] {
  const words = text.trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return ['Canteen Order'];
  const lines: string[] = [];
  let current = '';
  for (const word of words) {
    const next = current ? `${current} ${word}` : word;
    if (next.length <= maxChars) {
      current = next;
    } else {
      if (current) lines.push(current);
      current = word;
    }
  }
  if (current) lines.push(current);
  return lines;
}

/**
 * Builds a valid single-page PDF-1.4 document without external dependencies.
 */
export function buildReceiptPdfBlob(input: PdfReceiptInput): Blob {
  const pageWidth = 420;
  const pageHeight = 620;
  const margin = 28;
  const cmds: string[] = [];

  // Forest green header banner (#153F32)
  cmds.push('0.082 0.247 0.196 rg');
  cmds.push(`0 ${pageHeight - 82} ${pageWidth} 82 re f`);

  // Header title & subtitle in white
  cmds.push('1 1 1 rg');
  cmds.push(`BT /F2 14 Tf ${margin} ${pageHeight - 36} Td (${escapePdfText(input.title)}) Tj ET`);
  cmds.push('0.82 0.98 0.90 rg');
  cmds.push(`BT /F1 10 Tf ${margin} ${pageHeight - 56} Td (${escapePdfText(input.subtitle)}) Tj ET`);

  let y = pageHeight - 114;

  for (const [label, value] of input.rows) {
    cmds.push('0.36 0.42 0.40 rg');
    cmds.push(`BT /F1 10 Tf ${margin} ${y} Td (${escapePdfText(label)}) Tj ET`);
    cmds.push('0.09 0.14 0.12 rg');
    const cleanVal = value.slice(0, 38);
    cmds.push(`BT /F2 10 Tf ${pageWidth - margin - Math.min(200, cleanVal.length * 5.6)} ${y} Td (${escapePdfText(cleanVal)}) Tj ET`);
    y -= 22;
  }

  // Divider line
  cmds.push('0.84 0.88 0.86 RG 1 w');
  cmds.push(`${margin} ${y + 6} m ${pageWidth - margin} ${y + 6} l S`);
  y -= 16;

  // Items section
  cmds.push('0.082 0.247 0.196 rg');
  cmds.push(`BT /F2 10.5 Tf ${margin} ${y} Td (ITEMS ORDERED) Tj ET`);
  y -= 18;

  cmds.push('0.09 0.14 0.12 rg');
  for (const line of wrapLine(input.itemsSummary, 58).slice(0, 8)) {
    cmds.push(`BT /F1 10 Tf ${margin} ${y} Td (${escapePdfText(line)}) Tj ET`);
    y -= 15;
  }

  y -= 10;
  // Total highlight box
  cmds.push('0.96 0.97 0.96 rg');
  cmds.push(`${margin} ${y - 28} ${pageWidth - margin * 2} 38 re f`);
  cmds.push('0.082 0.247 0.196 rg');
  cmds.push(`BT /F2 12 Tf ${margin + 10} ${y - 14} Td (${escapePdfText(input.totalLabel)}) Tj ET`);
  cmds.push(`BT /F2 14 Tf ${pageWidth - margin - 10 - input.totalValue.length * 7.2} ${y - 14} Td (${escapePdfText(input.totalValue)}) Tj ET`);

  // Footer
  cmds.push('0.36 0.42 0.40 rg');
  cmds.push(`BT /F1 8.5 Tf ${margin} 44 Td (${escapePdfText(input.footerNote.slice(0, 68))}) Tj ET`);
  cmds.push(`BT /F1 8.5 Tf ${margin} 28 Td (${escapePdfText(`Generated: ${new Date().toLocaleString('en-IN')}`)}) Tj ET`);

  const stream = cmds.join('\n');

  const objects: string[] = [
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
    `3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageWidth} ${pageHeight}] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>\nendobj\n`,
    `4 0 obj\n<< /Length ${stream.length} >>\nstream\n${stream}\nendstream\nendobj\n`,
    '5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    '6 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\nendobj\n',
  ];

  let pdf = '%PDF-1.4\n';
  const offsets: number[] = [0];
  for (const obj of objects) {
    offsets.push(pdf.length);
    pdf += obj;
  }
  const xrefPos = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n`;
  pdf += '0000000000 65535 f \n';
  for (let i = 1; i < offsets.length; i++) {
    pdf += `${String(offsets[i]).padStart(10, '0')} 00000 n \n`;
  }
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefPos}\n%%EOF`;

  return new Blob([pdf], { type: 'application/pdf' });
}

export function triggerPdfDownload(blob: Blob, fileName: string): void {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = fileName;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export function buildOrderPdfInput(order: TrackedOrder, trackingUrl?: string): PdfReceiptInput {
  return {
    fileName: `SmartCanteen-Receipt-${order.tokenCode}.pdf`,
    title: 'SWAMINARAYAN UNIVERSITY',
    subtitle: 'Smart Canteen - Official Digital Receipt',
    rows: [
      ['Token Code', order.tokenCode],
      ['Pickup Slot', `${order.slotLabel}${order.slotWindow ? ` (${order.slotWindow})` : ''}`],
      ['Order Status', order.orderStatus.replace(/_/g, ' ')],
      ['Payment', order.merchantConfirmed ? 'Paid via UPI (Confirmed)' : 'UPI Evidence Submitted'],
    ],
    itemsSummary: order.itemsSummary,
    totalLabel: 'Total Paid',
    totalValue: `Rs. ${order.totalInr}`,
    footerNote: trackingUrl
      ? `Track live: ${trackingUrl}`
      : `Show token ${order.tokenCode} at the counter for pickup.`,
  };
}

export function downloadOrderPdfReceipt(order: TrackedOrder, trackingUrl?: string): Blob {
  const input = buildOrderPdfInput(order, trackingUrl);
  const blob = buildReceiptPdfBlob(input);
  triggerPdfDownload(blob, input.fileName);
  return blob;
}

export async function sendOrderPdfOnWhatsApp(
  order: TrackedOrder,
  trackingUrl?: string,
): Promise<'shared' | 'downloaded_and_opened'> {
  const input = buildOrderPdfInput(order, trackingUrl);
  const blob = buildReceiptPdfBlob(input);
  const pdfFile = new File([blob], input.fileName, { type: 'application/pdf' });
  const text = [
    '*SU Smart Canteen - Digital Receipt*',
    `Token: *${order.tokenCode}*`,
    `Pickup: ${order.slotLabel}${order.slotWindow ? ` (${order.slotWindow})` : ''}`,
    `Items: ${order.itemsSummary}`,
    `Total Paid: *Rs. ${order.totalInr}*`,
    `Status: ${order.orderStatus.replace(/_/g, ' ')}`,
    trackingUrl ? `Track Live: ${trackingUrl}` : '',
  ]
    .filter(Boolean)
    .join('\n');

  const nav = navigator as Navigator & {
    canShare?: (data: ShareData) => boolean;
  };
  if (typeof nav.share === 'function' && typeof nav.canShare === 'function') {
    try {
      if (nav.canShare({ files: [pdfFile] })) {
        await nav.share({
          title: `Smart Canteen Receipt ${order.tokenCode}`,
          text,
          files: [pdfFile],
        });
        return 'shared';
      }
    } catch {
      // Fall back to PDF download + WhatsApp wa.me link
    }
  }

  triggerPdfDownload(blob, input.fileName);
  window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener,noreferrer');
  return 'downloaded_and_opened';
}
