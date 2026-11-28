import type { SupabaseClient } from "@supabase/supabase-js";
import type { CloudWorkshopPayload } from "@/lib/cloud-workshop";
import { normalizeCloudWorkshopPayload } from "@/lib/cloud-workshop";
import type { AccessoryPurchase } from "@/lib/ledger";
import type { CustomerRecord, IndependentInvoiceRecord, SupplierInvoice } from "@/lib/workshop-storage";
import type { StoredOrder } from "@/lib/workshop";
import type { ExpenseRecord } from "@/lib/operations";
import type { Employee, PayrollWeek } from "@/lib/payroll";
import type { Draft } from "@/lib/storage";

type SourceRow<T> = { source_data: T };
type DocumentSourceRow = { source_kind: string; source_data: Draft | IndependentInvoiceRecord };
type AccessoryPurchaseRow = {
  id: string;
  accessory_id: string;
  label_snapshot: string;
  quantity: number;
  source_data: Record<string, unknown>;
};

export type RelationalWorkshopRows = {
  orders: SourceRow<StoredOrder>[];
  accessoryPurchases: AccessoryPurchaseRow[];
  supplierInvoices: SourceRow<SupplierInvoice>[];
  expenses: SourceRow<ExpenseRecord>[];
  employees: SourceRow<Employee>[];
  payrollWeeks: SourceRow<PayrollWeek>[];
  customers: SourceRow<CustomerRecord>[];
  documents: DocumentSourceRow[];
};

const dateKey = (value: unknown): string => typeof value === "string" ? value : "";
const sortByDate = <T,>(items: T[], getDate: (item: T) => unknown, getId: (item: T) => unknown): T[] =>
  [...items].sort((a, b) => dateKey(getDate(a)).localeCompare(dateKey(getDate(b))) ||
    String(getId(a) ?? "").localeCompare(String(getId(b) ?? "")));

/**
 * Compatibility projection for the existing UI/state model.
 * Each aggregate is read from its own relational row snapshot; the singleton
 * workshop_state JSONB document is not queried by this adapter.
 *
 * source_data remains a per-record compatibility snapshot until each domain's
 * typed-column mapper has its own verified parity tests.
 */
export function buildRelationalWorkshopPayload(rows: RelationalWorkshopRows): CloudWorkshopPayload {
  const accessoryPurchases: AccessoryPurchase[] = rows.accessoryPurchases.map((row) => {
    const { source_collection: _sourceCollection, ...source } = row.source_data;
    return {
      ...source,
      id: String(source.id ?? row.id),
      accessoryId: String(source.accessoryId ?? row.accessory_id),
      label: String(source.label ?? row.label_snapshot),
      quantity: Number(source.quantity ?? row.quantity),
    } as AccessoryPurchase;
  });

  return normalizeCloudWorkshopPayload({
    version: 1,
    orders: sortByDate(rows.orders.map((row) => row.source_data), (item) => item.createdAt, (item) => item.id),
    accessoryPurchases,
    supplierInvoices: sortByDate(rows.supplierInvoices.map((row) => row.source_data), (item) => item.date, (item) => item.id),
    expenses: sortByDate(rows.expenses.map((row) => row.source_data), (item) => item.startDate, (item) => item.id),
    employees: [...rows.employees.map((row) => row.source_data)].sort((a, b) => a.name.localeCompare(b.name, "fr")),
    payrollWeeks: sortByDate(rows.payrollWeeks.map((row) => row.source_data), (item) => item.weekStart, (item) => item.id),
    customers: [...rows.customers.map((row) => row.source_data)].sort((a, b) => a.name.localeCompare(b.name, "fr")),
    independentInvoices: sortByDate(
      rows.documents.filter((row) => row.source_kind === "legacy_independent_invoice")
        .map((row) => row.source_data as IndependentInvoiceRecord),
      (item) => item.invoiceDate,
      (item) => item.id,
    ),
    drafts: sortByDate(
      rows.documents.filter((row) => row.source_kind === "legacy_draft")
        .map((row) => row.source_data as Draft),
      (item) => item.createdAt,
      (item) => item.id,
    ),
  });
}

/** Read-only relational loader. It intentionally does not write or change app state. */
export async function loadRelationalWorkshopPayload(
  supabase: SupabaseClient,
): Promise<CloudWorkshopPayload> {
  const results = await Promise.all([
    supabase.from("cv_orders").select("source_data").order("id"),
    supabase.from("cv_accessory_stock_movements")
      .select("id,accessory_id,label_snapshot,quantity,source_data")
      .eq("movement_type", "purchase")
      .filter("source_data->>source_collection", "eq", "accessoryPurchases")
      .order("id"),
    supabase.from("cv_supplier_invoices").select("source_data").order("id"),
    supabase.from("cv_expenses").select("source_data").order("id"),
    supabase.from("cv_employees").select("source_data").order("id"),
    supabase.from("cv_payroll_weeks").select("source_data").order("id"),
    supabase.from("cv_customers").select("source_data").order("id"),
    supabase.from("cv_documents")
      .select("source_kind,source_data")
      .in("source_kind", ["legacy_draft", "legacy_independent_invoice"])
      .order("id"),
  ] as const);

  const firstError = results.find((result) => result.error)?.error;
  if (firstError) throw firstError;

  return buildRelationalWorkshopPayload({
    orders: (results[0].data ?? []) as SourceRow<StoredOrder>[],
    accessoryPurchases: (results[1].data ?? []) as AccessoryPurchaseRow[],
    supplierInvoices: (results[2].data ?? []) as SourceRow<SupplierInvoice>[],
    expenses: (results[3].data ?? []) as SourceRow<ExpenseRecord>[],
    employees: (results[4].data ?? []) as SourceRow<Employee>[],
    payrollWeeks: (results[5].data ?? []) as SourceRow<PayrollWeek>[],
    customers: (results[6].data ?? []) as SourceRow<CustomerRecord>[],
    documents: (results[7].data ?? []) as DocumentSourceRow[],
  });
}
