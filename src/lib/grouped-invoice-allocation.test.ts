import test from "node:test";
import assert from "node:assert/strict";
import { allocateGroupedInvoiceLines } from "./grouped-invoice-allocation";

const order = (id: string, number: string, amount: number) => ({
  id, number, totalTTC: amount,
  lines: { glass: [], services: [{ name: "Service", unit: "m²" as const, quantity: 1, unitPrice: amount }], accessories: [] },
});

test("allocates across orders in supplied order and splits the last line", () => {
  const result = allocateGroupedInvoiceLines([order("1", "C1", 5000), order("2", "C2", 5000), order("3", "C3", 5000)], 7000);
  assert.deepEqual(result.map(line => [line.orderNumber, line.amount, line.quantity]), [
    ["C1", 5000, 1], ["C2", 2000, 0.4],
  ]);
  assert.equal(result.reduce((sum, line) => sum + line.amount, 0), 7000);
});

test("splits glass by proportional billed surface while preserving dimensions and unit price", () => {
  const result = allocateGroupedInvoiceLines([{
    id: "1", number: "C1", totalTTC: 1040.4,
    lines: { glass: [{ label: "Verre", widthMm: 1000, heightMm: 1000, quantity: 2, pricePerM2: 500 }], services: [], accessories: [] },
  }], 510);
  assert.equal(result.length, 1);
  assert.equal(result[0].unit, "m²");
  assert.equal(result[0].unitPrice, 500);
  assert.equal(result[0].amount, 510);
  assert.ok(result[0].quantity < result[0].originalQuantity);
  assert.equal(result[0].detail, "1.00 × 1.00 m");
});

test("allows fractional accessory quantity and exact cents", () => {
  const result = allocateGroupedInvoiceLines([{
    id: "1", number: "C1", totalTTC: 1000,
    lines: { glass: [], services: [], accessories: [{ label: "Poignée", quantity: 1, unitPrice: 1000 }] },
  }], 333.33);
  assert.equal(result[0].quantity, 0.33333);
  assert.equal(result[0].amount, 333.33);
});

test("rejects invoice totals above selected unbilled line value", () => {
  assert.throws(() => allocateGroupedInvoiceLines([order("1", "C1", 500)], 500.01), /dépasse/);
});

test("does not mutate source orders", () => {
  const source = order("1", "C1", 1000);
  const before = structuredClone(source);
  allocateGroupedInvoiceLines([source], 250);
  assert.deepEqual(source, before);
});

test("continues from previously invoiced source quantity on the next visit", () => {
  const source = {
    id: "1", number: "C1", totalTTC: 1000,
    lines: { glass: [], services: [{ name: "Service", unit: "m²" as const, quantity: 1, unitPrice: 1000 }], accessories: [] },
  };
  const first = allocateGroupedInvoiceLines([source], 250);
  assert.equal(first[0].allocatedSourceQuantity, 0.25);
  const second = allocateGroupedInvoiceLines([source], 750, [{
    orderLineId: first[0].orderLineId,
    orderId: first[0].orderId,
    sourceQuantity: first[0].allocatedSourceQuantity,
    amount: first[0].amount,
  }]);
  assert.equal(second[0].amount, 750);
  assert.equal(second[0].quantity, 0.75);
});

test("reconciles per-line cent rounding to the canonical order total", () => {
  const source = {
    id: "rounding", number: "C-rounding", totalTTC: 0.67,
    lines: {
      glass: [],
      services: [
        { name: "Service A", unit: "m²" as const, quantity: 1, unitPrice: 0.335 },
        { name: "Service B", unit: "m²" as const, quantity: 1, unitPrice: 0.335 },
      ],
      accessories: [],
    },
  };
  const result = allocateGroupedInvoiceLines([source], 0.67);
  assert.deepEqual(result.map(line => line.amount), [0.34, 0.33]);
  assert.equal(result.reduce((sum, line) => sum + line.amount, 0), 0.67);
});
