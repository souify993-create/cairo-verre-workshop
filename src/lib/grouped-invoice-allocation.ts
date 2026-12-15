import { areaM2, type AccessoryLine, type GlassLine, type ServiceLine } from "./calculations";

export type InvoiceAllocationOrder = {
  id: string;
  number: string;
  totalTTC?: number;
  lineIds?: { glass: string[]; services: string[]; accessories: string[] };
  lines: { glass: GlassLine[]; services: ServiceLine[]; accessories: AccessoryLine[] };
};

export type AllocatedInvoiceLine = {
  orderId: string;
  orderNumber: string;
  orderLineId: string;
  lineKind: "glass" | "service" | "accessory";
  sourceLineIndex: number;
  label: string;
  detail: string;
  quantity: number;
  unit: string;
  unitPrice: number;
  amount: number;
  originalQuantity: number;
  sourceQuantity: number;
  allocatedSourceQuantity: number;
  originalAmount: number;
};

export type ExistingLineAllocation = { orderLineId: string; orderId: string; sourceQuantity: number; amount: number };

/**
 * Allocates a requested invoice value over delivered orders and their original
 * lines in the order supplied by the caller. Partial lines are represented as
 * proportional quantities; source orders are never mutated.
 *
 * All monetary decisions are made in integer cents so the invoice total is exact.
 */
export function allocateGroupedInvoiceLines(
  orders: InvoiceAllocationOrder[],
  requestedTotal: number,
  existingAllocations: ExistingLineAllocation[] = [],
): AllocatedInvoiceLine[] {
  if (!Number.isFinite(requestedTotal) || requestedTotal <= 0) {
    throw new Error("Le montant de la facture doit être supérieur à zéro.");
  }
  if (!orders.length) throw new Error("Sélectionnez au moins une commande.");

  const requestedCents = Math.round(requestedTotal * 100);
  const sourceLines: AllocatedInvoiceLine[] = [];
  const existingByLine = new Map(existingAllocations.map(item => [item.orderLineId, item]));

  for (const order of orders) {
    const orderStart = sourceLines.length;
    for (const [index, line] of order.lines.glass.entries()) {
      const quantity = Number(line.quantity);
      const unitPrice = Number(line.pricePerM2);
      const billedQuantity = areaM2(Number(line.widthMm), Number(line.heightMm), quantity);
      const amount = Math.round(billedQuantity * unitPrice * 100) / 100;
      const orderLineId = order.lineIds?.glass[index] ?? order.id + ":glass:" + (index + 1);
      const previous = existingByLine.get(orderLineId);
      const remainingSourceQuantity = Math.max(0, quantity - (previous?.sourceQuantity ?? 0));
      const remainingAmount = Math.max(0, Math.round((amount - (previous?.amount ?? 0)) * 100) / 100);
      const remainingDisplayQuantity = billedQuantity * (quantity > 0 ? remainingSourceQuantity / quantity : 0);
      if (remainingAmount > 0 && remainingSourceQuantity > 0) sourceLines.push({
        orderId: order.id, orderNumber: order.number, orderLineId, lineKind: "glass", sourceLineIndex: index,
        label: line.label || "Vitrage",
        detail: (Number(line.widthMm) / 1000).toFixed(2) + " × " + (Number(line.heightMm) / 1000).toFixed(2) + " m",
        quantity: remainingDisplayQuantity, unit: "m²", unitPrice, amount: remainingAmount, originalQuantity: billedQuantity, sourceQuantity: remainingSourceQuantity, allocatedSourceQuantity: remainingSourceQuantity, originalAmount: remainingAmount,
      });
    }
    for (const [index, line] of order.lines.services.entries()) {
      const quantity = Number(line.quantity);
      const unitPrice = Number(line.unitPrice);
      const amount = Math.round(quantity * unitPrice * 100) / 100;
      const orderLineId = order.lineIds?.services[index] ?? order.id + ":service:" + (index + 1);
      const previous = existingByLine.get(orderLineId);
      const remainingSourceQuantity = Math.max(0, quantity - (previous?.sourceQuantity ?? 0));
      const remainingAmount = Math.max(0, Math.round((amount - (previous?.amount ?? 0)) * 100) / 100);
      if (remainingAmount > 0 && remainingSourceQuantity > 0) sourceLines.push({
        orderId: order.id, orderNumber: order.number, orderLineId, lineKind: "service", sourceLineIndex: index,
        label: line.name, detail: "", quantity: remainingSourceQuantity, unit: line.unit, unitPrice, amount: remainingAmount,
        originalQuantity: quantity, sourceQuantity: remainingSourceQuantity, allocatedSourceQuantity: remainingSourceQuantity, originalAmount: remainingAmount,
      });
    }
    for (const [index, line] of order.lines.accessories.entries()) {
      const quantity = Number(line.quantity);
      const unitPrice = Number(line.unitPrice);
      const amount = Math.round(quantity * unitPrice * 100) / 100;
      const orderLineId = order.lineIds?.accessories[index] ?? order.id + ":accessory:" + (index + 1);
      const previous = existingByLine.get(orderLineId);
      const remainingSourceQuantity = Math.max(0, quantity - (previous?.sourceQuantity ?? 0));
      const remainingAmount = Math.max(0, Math.round((amount - (previous?.amount ?? 0)) * 100) / 100);
      if (remainingAmount > 0 && remainingSourceQuantity > 0) sourceLines.push({
        orderId: order.id, orderNumber: order.number, orderLineId, lineKind: "accessory", sourceLineIndex: index,
        label: line.label || "Accessoire", detail: "", quantity: remainingSourceQuantity, unit: "unité", unitPrice, amount: remainingAmount,
        originalQuantity: quantity, sourceQuantity: remainingSourceQuantity, allocatedSourceQuantity: remainingSourceQuantity, originalAmount: remainingAmount,
      });
    }
    if (Number.isFinite(order.totalTTC)) {
      const previouslyInvoicedCents = existingAllocations
        .filter(item => item.orderId === order.id)
        .reduce((sum, item) => sum + Math.round(item.amount * 100), 0);
      const remainingOrderCents = Math.round(Number(order.totalTTC) * 100) - previouslyInvoicedCents;
      const orderLines = sourceLines.slice(orderStart);
      const remainingLinesCents = orderLines.reduce((sum, line) => sum + Math.round(line.amount * 100), 0);
      const roundingAdjustment = remainingOrderCents - remainingLinesCents;
      if (roundingAdjustment !== 0 && orderLines.length) {
        const lastLine = orderLines[orderLines.length - 1];
        const adjustedAmount = Math.round((lastLine.amount * 100) + roundingAdjustment) / 100;
        if (adjustedAmount > 0) {
          lastLine.amount = adjustedAmount;
          lastLine.originalAmount = Math.round((lastLine.originalAmount * 100) + roundingAdjustment) / 100;
        }
      }
    }
  }

  const availableCents = sourceLines.reduce((sum, line) => sum + Math.round(line.amount * 100), 0);
  if (requestedCents > availableCents) {
    throw new Error("Le montant demandé dépasse la valeur encore disponible des commandes sélectionnées.");
  }

  let remainingCents = requestedCents;
  const allocations: AllocatedInvoiceLine[] = [];
  for (const source of sourceLines) {
    if (remainingCents <= 0) break;
    const sourceCents = Math.round(source.amount * 100);
    const allocatedCents = Math.min(sourceCents, remainingCents);
    if (allocatedCents <= 0) continue;
    const ratio = allocatedCents / sourceCents;
    const quantity = allocatedCents === sourceCents
      ? source.quantity
      : Math.round(source.quantity * ratio * 1_000_000) / 1_000_000;
    const allocatedSourceQuantity = allocatedCents === sourceCents
      ? source.sourceQuantity
      : Math.round(source.sourceQuantity * ratio * 1_000_000) / 1_000_000;
    allocations.push({
      ...source,
      quantity,
      allocatedSourceQuantity,
      amount: allocatedCents / 100,
    });
    remainingCents -= allocatedCents;
  }

  if (remainingCents !== 0) {
    throw new Error("Impossible de répartir exactement le montant demandé sur les lignes.");
  }
  return allocations;
}
