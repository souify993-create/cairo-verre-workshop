import test from "node:test";
import assert from "node:assert/strict";
import { areWorkshopPayloadsEquivalent, buildRelationalWorkshopPayload, fetchAllRows, type RelationalWorkshopRows } from "./relational-workshop";

const emptyChildren = {
  orderLines: [], orderAccessories: [], orderPayments: [], orderRefunds: [], orderAvoirs: [],
  supplierInvoiceLines: [], supplierPayments: [], attendance: [], advances: [], salaryPayments: [], documentLines: [],
};

test("relational projection rebuilds collections and nested records from child rows", () => {
  const rows = {
    ...emptyChildren,
    orders: [{ source_data: { id: "order-1", number: "#C1", customer: "Client A", status: "draft", totalTTC: 50,
      accessories: [], payments: [], refunds: [], avoirs: [], lines: { glass: [], services: [], accessories: [] },
      createdAt: "2026-11-20", updatedAt: "2026-11-20" } }],
    orderLines: [
      { order_id: "order-1", line_type: "glass", position: 1, source_data: { label: "Verre clair" } },
      { order_id: "order-1", line_type: "service", position: 2, source_data: { name: "Biseau" } },
      { order_id: "order-1", line_type: "accessory", position: 3, source_data: { label: "Poignée vendue" } },
    ],
    orderAccessories: [{ order_id: "order-1", position: 1, source_data: { accessoryId: "handle", label: "Poignée stock", quantity: 2 } }],
    orderPayments: [
      { order_id: "order-1", position: 2, source_data: { id: "pay-2", amount: 20, method: "Virement" } },
      { order_id: "order-1", position: 1, source_data: { id: "pay-1", amount: 30, method: "Espèces" } },
    ],
    orderRefunds: [{ order_id: "order-1", position: 1, source_data: { id: "refund-1", amount: 5 } }],
    orderAvoirs: [{ order_id: "order-1", position: 1, source_data: { id: "avoir-1", amount: 10 } }],
    accessoryPurchases: [{ id: "purchase-1", accessory_id: "handle", label_snapshot: "Poignée", quantity: 4,
      source_data: { id: "purchase-1", accessoryId: "handle", label: "Poignée", quantity: 4, source_collection: "accessoryPurchases" } }],
    supplierInvoices: [{ source_data: { id: "supplier-1", supplier: "Supplier", invoiceNumber: "F-1", date: "2026-11-20", category: "glass",
      lines: [], payments: [], totalHT: 10, totalTVA: 2, totalTTC: 12, paidAmount: 0, paymentMethod: "Non réglé" } }],
    supplierInvoiceLines: [{ supplier_invoice_id: "supplier-1", position: 0, source_data: { label: "Verre achat", kind: "glass" } }],
    supplierPayments: [{ supplier_invoice_id: "supplier-1", position: 1, source_data: { id: "sp-1", amount: 0, method: "Virement" } }],
    expenses: [{ source_data: { id: "expense-1", name: "Rent", category: "Loyer", amount: 100, frequency: "Mois", paymentMethod: "Espèces", startDate: "2026-11-01" } }],
    employees: [{ source_data: { id: "employee-1", name: "Ali", weeklySalary: 1000, active: true } }],
    payrollWeeks: [{ source_data: { id: "week-1", employeeId: "employee-1", weekStart: "2026-11-16", attendance: [], advances: [], salaryPayments: [] } }],
    attendance: [{ payroll_week_id: "week-1", position: 1, source_data: { date: "2026-11-16", hours: 8 } }],
    advances: [{ payroll_week_id: "week-1", position: 1, source_data: { id: "advance-1", amount: 100 } }],
    salaryPayments: [{ payroll_week_id: "week-1", position: 1, source_data: { id: "salary-1", amount: 900 } }],
    customers: [{ source_data: { id: "customer-1", name: "Client A", phone: "0600000000" } }],
    documents: [
      { id: "draft-1", source_kind: "legacy_draft", source_data: { id: "draft-1", number: "#C2", customer: "Client B", createdAt: "2026-11-21", glass: [], services: [], accessories: [], total: 0 } },
      { id: "invoice-doc-1", source_kind: "legacy_independent_invoice", source_data: { id: "invoice-doc-1", invoiceNumber: "FA-1", invoiceDate: "2026-11-22",
        customer: { name: "Client C", phone: "", address: "", ice: "", taxId: "" }, lines: [], totalTTC: 0, createdAt: "2026-11-22", updatedAt: "2026-11-22" } },
    ],
    documentLines: [
      { document_id: "draft-1", line_kind: "glass", position: 0, source_data: { label: "Verre devis" } },
      { document_id: "invoice-doc-1", line_kind: "item", position: 0, source_data: { label: "Article facture" } },
    ],
  } as unknown as RelationalWorkshopRows;

  const payload = buildRelationalWorkshopPayload(rows);
  assert.equal(payload.orders.length, 1);
  assert.equal(payload.orders[0]?.lines.glass[0]?.label, "Verre clair");
  assert.equal(payload.orders[0]?.lines.services[0]?.name, "Biseau");
  assert.equal(payload.orders[0]?.lines.accessories[0]?.label, "Poignée vendue");
  assert.equal(payload.orders[0]?.accessories[0]?.quantity, 2);
  assert.deepEqual(payload.orders[0]?.payments.map((payment) => payment.id), ["pay-1", "pay-2"]);
  assert.equal(payload.orders[0]?.refunds?.[0]?.id, "refund-1");
  assert.equal(payload.orders[0]?.avoirs?.[0]?.id, "avoir-1");
  assert.equal(payload.accessoryPurchases.length, 1);
  assert.equal("source_collection" in payload.accessoryPurchases[0]!, false);
  assert.equal(payload.supplierInvoices[0]?.lines[0]?.label, "Verre achat");
  assert.equal(payload.supplierInvoices[0]?.payments?.[0]?.id, "sp-1");
  assert.equal(payload.payrollWeeks[0]?.attendance[0]?.hours, 8);
  assert.equal(payload.payrollWeeks[0]?.advances[0]?.id, "advance-1");
  assert.equal(payload.payrollWeeks[0]?.salaryPayments[0]?.id, "salary-1");
  assert.equal(payload.customers?.length, 1);
  assert.equal(payload.drafts[0]?.glass[0]?.label, "Verre devis");
  assert.equal(payload.independentInvoices?.[0]?.lines[0]?.label, "Article facture");
  assert.equal(areWorkshopPayloadsEquivalent(payload, { ...payload, orders: [...payload.orders].reverse() }), true);
  assert.equal(areWorkshopPayloadsEquivalent(payload, {
    ...payload,
    orders: [{ ...payload.orders[0]!, payments: [...payload.orders[0]!.payments].reverse() }],
  }), false);
});

test("relational compatibility projection sorts date-based collections deterministically", () => {
  const rows = {
    ...emptyChildren,
    orders: [
      { source_data: { id: "later", createdAt: "2026-11-22", lines: { glass: [], services: [], accessories: [] }, accessories: [], payments: [], refunds: [], avoirs: [] } },
      { source_data: { id: "earlier", createdAt: "2026-11-20", lines: { glass: [], services: [], accessories: [] }, accessories: [], payments: [], refunds: [], avoirs: [] } },
    ],
    accessoryPurchases: [], supplierInvoices: [], expenses: [], employees: [], payrollWeeks: [], customers: [], documents: [],
  } as unknown as RelationalWorkshopRows;
  const payload = buildRelationalWorkshopPayload(rows);
  assert.deepEqual(payload.orders.map(order => order.id), ["earlier", "later"]);
});

test("relational row loader paginates beyond the Supabase default row limit", async () => {
  const requested: Array<[number, number]> = [];
  const rows = await fetchAllRows<number>(async (from, to) => {
    requested.push([from, to]);
    if (from === 0) return { data: Array.from({ length: 1000 }, (_, index) => index), error: null };
    return { data: [1000], error: null };
  });
  assert.equal(rows.length, 1001);
  assert.deepEqual(requested, [[0, 999], [1000, 1999]]);
});
