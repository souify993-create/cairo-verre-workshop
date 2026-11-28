import test from "node:test";
import assert from "node:assert/strict";
import { buildRelationalWorkshopPayload, type RelationalWorkshopRows } from "./relational-workshop";

test("relational compatibility projection rebuilds every legacy collection from row snapshots", () => {
  const rows = {
    orders: [{ source_data: { id: "order-1", number: "#C1", customer: "Client A", status: "draft", totalTTC: 50, accessories: [], payments: [], refunds: [], lines: { glass: [], services: [], accessories: [] }, createdAt: "2026-11-20", updatedAt: "2026-11-20" } }],
    accessoryPurchases: [{
      id: "purchase-1", accessory_id: "poignee", label_snapshot: "Poignée", quantity: 4,
      source_data: { id: "purchase-1", accessoryId: "poignee", label: "Poignée", quantity: 4, source_collection: "accessoryPurchases" },
    }],
    supplierInvoices: [{ source_data: { id: "invoice-1", supplier: "Supplier", invoiceNumber: "F-1", date: "2026-11-20", category: "glass", lines: [], totalHT: 10, totalTVA: 2, totalTTC: 12, paidAmount: 0, paymentMethod: "Non réglé" } }],
    expenses: [{ source_data: { id: "expense-1", name: "Rent", category: "Loyer", amount: 100, frequency: "Mois", paymentMethod: "Espèces", startDate: "2026-11-01" } }],
    employees: [{ source_data: { id: "employee-1", name: "Ali", weeklySalary: 1000, active: true } }],
    payrollWeeks: [{ source_data: { id: "week-1", employeeId: "employee-1", weekStart: "2026-11-16", attendance: [], advances: [], salaryPayments: [] } }],
    customers: [{ source_data: { id: "customer-1", name: "Client A", phone: "0600000000" } }],
    documents: [
      { source_kind: "legacy_draft", source_data: { id: "draft-1", number: "#C2", customer: "Client B", createdAt: "2026-11-21", glass: [], services: [], accessories: [], total: 0 } },
      { source_kind: "legacy_independent_invoice", source_data: { id: "invoice-doc-1", invoiceNumber: "FA-1", invoiceDate: "2026-11-22", customer: { name: "Client C", phone: "", address: "", ice: "", taxId: "" }, lines: [], totalTTC: 0, createdAt: "2026-11-22", updatedAt: "2026-11-22" } },
    ],
  } as unknown as RelationalWorkshopRows;

  const payload = buildRelationalWorkshopPayload(rows);
  assert.equal(payload.orders.length, 1);
  assert.equal(payload.accessoryPurchases.length, 1);
  assert.equal(payload.accessoryPurchases[0].id, "purchase-1");
  assert.equal("source_collection" in payload.accessoryPurchases[0], false);
  assert.equal(payload.supplierInvoices.length, 1);
  assert.equal(payload.expenses.length, 1);
  assert.equal(payload.employees.length, 1);
  assert.equal(payload.payrollWeeks.length, 1);
  assert.equal(payload.customers?.length, 1);
  assert.equal(payload.drafts.length, 1);
  assert.equal(payload.independentInvoices?.length, 1);
});

test("relational compatibility projection sorts date-based collections deterministically", () => {
  const rows = {
    orders: [
      { source_data: { id: "later", createdAt: "2026-11-22" } },
      { source_data: { id: "earlier", createdAt: "2026-11-20" } },
    ],
    accessoryPurchases: [],
    supplierInvoices: [],
    expenses: [],
    employees: [],
    payrollWeeks: [],
    customers: [],
    documents: [],
  } as unknown as RelationalWorkshopRows;
  const payload = buildRelationalWorkshopPayload(rows);
  assert.deepEqual(payload.orders.map(order => order.id), ["earlier", "later"]);
});
