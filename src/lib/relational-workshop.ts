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
type DocumentSourceRow = { id?: string; source_kind: string; source_data: Draft | IndependentInvoiceRecord };
type AccessoryPurchaseRow = { id: string; accessory_id: string; label_snapshot: string; quantity: number; source_data: Record<string, unknown> };
type ChildRow = { order_id?: string; supplier_invoice_id?: string; payroll_week_id?: string; document_id?: string; line_type?: string; line_kind?: string; position?: number; source_data: Record<string, unknown> };
type PaymentRow = { order_id?: string; supplier_invoice_id?: string; payroll_week_id?: string; position?: number; source_data: Record<string, unknown> };
type PageResponse<T> = { data: T[] | null; error: { message: string } | null };
const RELATIONAL_PAGE_SIZE = 1000;

/** Reads every row in stable, bounded pages; Supabase REST otherwise caps large result sets. */
export async function fetchAllRows<T>(
  fetchPage: (from: number, to: number) => PromiseLike<PageResponse<T>>,
): Promise<T[]> {
  const rows: T[] = [];
  for (let from = 0; ; from += RELATIONAL_PAGE_SIZE) {
    const { data, error } = await fetchPage(from, from + RELATIONAL_PAGE_SIZE - 1);
    if (error) throw new Error(error.message);
    const page = data ?? [];
    rows.push(...page);
    if (page.length < RELATIONAL_PAGE_SIZE) return rows;
  }
}


export type RelationalWorkshopRows = {
  orders: SourceRow<StoredOrder>[];
  orderLines: ChildRow[];
  orderAccessories: ChildRow[];
  orderPayments: PaymentRow[];
  orderRefunds: PaymentRow[];
  orderAvoirs: PaymentRow[];
  accessoryPurchases: AccessoryPurchaseRow[];
  supplierInvoices: SourceRow<SupplierInvoice>[];
  supplierInvoiceLines: ChildRow[];
  supplierPayments: PaymentRow[];
  expenses: SourceRow<ExpenseRecord>[];
  employees: SourceRow<Employee>[];
  payrollWeeks: SourceRow<PayrollWeek>[];
  attendance: ChildRow[];
  advances: PaymentRow[];
  salaryPayments: PaymentRow[];
  customers: SourceRow<CustomerRecord>[];
  documents: DocumentSourceRow[];
  documentLines: ChildRow[];
};

const dateKey = (value: unknown): string => typeof value === "string" ? value : "";
const sortByDate = <T,>(items: T[], getDate: (item: T) => unknown, getId: (item: T) => unknown): T[] =>
  [...items].sort((a, b) => dateKey(getDate(a)).localeCompare(dateKey(getDate(b))) || String(getId(a) ?? "").localeCompare(String(getId(b) ?? "")));
const children = (rows: ChildRow[], key: "order_id" | "supplier_invoice_id" | "payroll_week_id" | "document_id", id: string): Record<string, unknown>[] =>
  rows.filter((row) => row[key] === id).sort((a, b) => (a.position ?? 0) - (b.position ?? 0)).map((row) => row.source_data);
const payments = (rows: PaymentRow[], key: "order_id" | "supplier_invoice_id" | "payroll_week_id", id: string): Record<string, unknown>[] =>
  rows.filter((row) => row[key] === id).sort((a, b) => (a.position ?? 0) - (b.position ?? 0)).map((row) => row.source_data);

/** Rebuilds the legacy UI model from relational parent and child records, without reading workshop_state. */
export function buildRelationalWorkshopPayload(rows: RelationalWorkshopRows): CloudWorkshopPayload {
  const accessoryPurchases: AccessoryPurchase[] = rows.accessoryPurchases.map((row) => {
    const { source_collection: _sourceCollection, ...source } = row.source_data;
    return { ...source, id: String(source.id ?? row.id), accessoryId: String(source.accessoryId ?? row.accessory_id),
      label: String(source.label ?? row.label_snapshot), quantity: Number(source.quantity ?? row.quantity) } as AccessoryPurchase;
  });

  const orders = rows.orders.map(({ source_data: source }) => {
    const id = String(source.id);
    const lineRows = rows.orderLines.filter((row) => row.order_id === id);
    const lines = {
      glass: lineRows.filter((row) => row.line_type === "glass").sort((a,b)=>(a.position??0)-(b.position??0)).map(row=>row.source_data),
      services: lineRows.filter((row) => row.line_type === "service").sort((a,b)=>(a.position??0)-(b.position??0)).map(row=>row.source_data),
      accessories: lineRows.filter((row) => row.line_type === "accessory").sort((a,b)=>(a.position??0)-(b.position??0)).map(row=>row.source_data),
    };
    return { ...source, lines,
      accessories: children(rows.orderAccessories, "order_id", id),
      payments: payments(rows.orderPayments, "order_id", id),
      refunds: payments(rows.orderRefunds, "order_id", id),
      avoirs: payments(rows.orderAvoirs, "order_id", id),
    } as StoredOrder;
  });

  const supplierInvoices = rows.supplierInvoices.map(({ source_data: source }) => {
    const id = String(source.id);
    return { ...source, lines: children(rows.supplierInvoiceLines, "supplier_invoice_id", id),
      payments: payments(rows.supplierPayments, "supplier_invoice_id", id) } as SupplierInvoice;
  });
  const payrollWeeks = rows.payrollWeeks.map(({ source_data: source }) => {
    const id = String(source.id);
    return { ...source, attendance: children(rows.attendance, "payroll_week_id", id),
      advances: payments(rows.advances, "payroll_week_id", id),
      salaryPayments: payments(rows.salaryPayments, "payroll_week_id", id) } as PayrollWeek;
  });
  const documents = rows.documents.map((row) => {
    const id = String(row.id ?? row.source_data.id);
    const lines = children(rows.documentLines, "document_id", id);
    if (row.source_kind === "legacy_draft") {
      const draft = row.source_data as Draft;
      return { source_kind: row.source_kind, source_data: { ...draft,
        glass: lines.filter((line) => rows.documentLines.some((r) => r.document_id === id && r.source_data === line && r.line_kind === "glass")),
        services: lines.filter((line) => rows.documentLines.some((r) => r.document_id === id && r.source_data === line && r.line_kind === "service")),
        accessories: lines.filter((line) => rows.documentLines.some((r) => r.document_id === id && r.source_data === line && r.line_kind === "accessory")),
      } as Draft } as DocumentSourceRow;
    }
    return { source_kind: row.source_kind, source_data: { ...(row.source_data as IndependentInvoiceRecord), lines } } as DocumentSourceRow;
  });

  return normalizeCloudWorkshopPayload({
    version: 1,
    orders: sortByDate(orders, (item) => item.createdAt, (item) => item.id),
    accessoryPurchases,
    supplierInvoices: sortByDate(supplierInvoices, (item) => item.date, (item) => item.id),
    expenses: sortByDate(rows.expenses.map((row) => row.source_data), (item) => item.startDate, (item) => item.id),
    employees: [...rows.employees.map((row) => row.source_data)].sort((a, b) => a.name.localeCompare(b.name, "fr")),
    payrollWeeks: sortByDate(payrollWeeks, (item) => item.weekStart, (item) => item.id),
    customers: [...rows.customers.map((row) => row.source_data)].sort((a, b) => a.name.localeCompare(b.name, "fr")),
    independentInvoices: sortByDate(documents.filter((row) => row.source_kind === "legacy_independent_invoice")
      .map((row) => row.source_data as IndependentInvoiceRecord), (item) => item.invoiceDate, (item) => item.id),
    drafts: sortByDate(documents.filter((row) => row.source_kind === "legacy_draft")
      .map((row) => row.source_data as Draft), (item) => item.createdAt, (item) => item.id),
  });
}

function sortById<T extends { id?: string }>(items: T[]): T[] {
  return [...items].sort((a, b) => String(a.id ?? "").localeCompare(String(b.id ?? "")));
}

function canonicalJson(value: unknown): string {
  const normalize = (item: unknown): unknown => {
    if (Array.isArray(item)) return item.map(normalize);
    if (item && typeof item === "object") {
      return Object.fromEntries(Object.entries(item as Record<string, unknown>)
        .filter(([, child]) => child !== undefined)
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([key, child]) => [key, normalize(child)]));
    }
    return item;
  };
  return JSON.stringify(normalize(value));
}

/** Compares all business collections exactly, ignoring only top-level collection order. */
export function areWorkshopPayloadsEquivalent(
  legacy: CloudWorkshopPayload,
  relational: CloudWorkshopPayload,
): boolean {
  const sortCollections = (payload: CloudWorkshopPayload) => ({
    version: payload.version,
    orders: sortById(payload.orders),
    accessoryPurchases: sortById(payload.accessoryPurchases),
    supplierInvoices: sortById(payload.supplierInvoices),
    expenses: sortById(payload.expenses),
    employees: sortById(payload.employees),
    payrollWeeks: sortById(payload.payrollWeeks),
    customers: sortById(payload.customers ?? []),
    independentInvoices: sortById(payload.independentInvoices ?? []),
    drafts: sortById(payload.drafts),
  });
  return canonicalJson(sortCollections(legacy)) === canonicalJson(sortCollections(relational));
}

/** Read-only relational loader. The live app remains on workshop_state until parity is proven. */
export async function loadRelationalWorkshopPayload(supabase: SupabaseClient): Promise<CloudWorkshopPayload> {
  const results = await Promise.all([
    fetchAllRows<SourceRow<StoredOrder>>((from, to) => supabase.from("cv_orders").select("source_data").order("id").range(from, to)),
    fetchAllRows<ChildRow>((from, to) => supabase.from("cv_order_lines").select("order_id,line_type,position,source_data")
      .order("order_id").order("line_type").order("position").range(from, to)),
    fetchAllRows<ChildRow>((from, to) => supabase.from("cv_order_accessories").select("order_id,position,source_data")
      .order("order_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_order_payments").select("order_id,position,source_data")
      .order("order_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_order_refunds").select("order_id,position,source_data")
      .order("order_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_order_avoirs").select("order_id,position,source_data")
      .order("order_id").order("position").range(from, to)),
    fetchAllRows<AccessoryPurchaseRow>((from, to) => supabase.from("cv_accessory_stock_movements")
      .select("id,accessory_id,label_snapshot,quantity,source_data")
      .eq("movement_type", "purchase").filter("source_data->>source_collection", "eq", "accessoryPurchases")
      .order("id").range(from, to)),
    fetchAllRows<SourceRow<SupplierInvoice>>((from, to) => supabase.from("cv_supplier_invoices").select("source_data").order("id").range(from, to)),
    fetchAllRows<ChildRow>((from, to) => supabase.from("cv_supplier_invoice_lines").select("supplier_invoice_id,position,source_data")
      .order("supplier_invoice_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_supplier_payments").select("supplier_invoice_id,position,source_data")
      .order("supplier_invoice_id").order("position").range(from, to)),
    fetchAllRows<SourceRow<ExpenseRecord>>((from, to) => supabase.from("cv_expenses").select("source_data").order("id").range(from, to)),
    fetchAllRows<SourceRow<Employee>>((from, to) => supabase.from("cv_employees").select("source_data").order("id").range(from, to)),
    fetchAllRows<SourceRow<PayrollWeek>>((from, to) => supabase.from("cv_payroll_weeks").select("source_data").order("id").range(from, to)),
    fetchAllRows<ChildRow>((from, to) => supabase.from("cv_employee_attendance").select("payroll_week_id,position,source_data")
      .order("payroll_week_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_employee_advances").select("payroll_week_id,position,source_data")
      .order("payroll_week_id").order("position").range(from, to)),
    fetchAllRows<PaymentRow>((from, to) => supabase.from("cv_employee_salary_payments").select("payroll_week_id,position,source_data")
      .order("payroll_week_id").order("position").range(from, to)),
    fetchAllRows<SourceRow<CustomerRecord>>((from, to) => supabase.from("cv_customers").select("source_data").order("id").range(from, to)),
    fetchAllRows<DocumentSourceRow>((from, to) => supabase.from("cv_documents").select("id,source_kind,source_data")
      .in("source_kind", ["legacy_draft", "legacy_independent_invoice"]).order("id").range(from, to)),
    fetchAllRows<ChildRow>((from, to) => supabase.from("cv_document_lines").select("document_id,line_kind,position,source_data")
      .order("document_id").order("position").range(from, to)),
  ] as const);
  const error = results.find((result) => result.error)?.error;
  if (error) throw error;
  return buildRelationalWorkshopPayload({
    orders: (results[0].data ?? []) as SourceRow<StoredOrder>[],
    orderLines: (results[1].data ?? []) as ChildRow[],
    orderAccessories: (results[2].data ?? []) as ChildRow[],
    orderPayments: (results[3].data ?? []) as PaymentRow[],
    orderRefunds: (results[4].data ?? []) as PaymentRow[],
    orderAvoirs: (results[5].data ?? []) as PaymentRow[],
    accessoryPurchases: (results[6].data ?? []) as AccessoryPurchaseRow[],
    supplierInvoices: (results[7].data ?? []) as SourceRow<SupplierInvoice>[],
    supplierInvoiceLines: (results[8].data ?? []) as ChildRow[],
    supplierPayments: (results[9].data ?? []) as PaymentRow[],
    expenses: (results[10].data ?? []) as SourceRow<ExpenseRecord>[],
    employees: (results[11].data ?? []) as SourceRow<Employee>[],
    payrollWeeks: (results[12].data ?? []) as SourceRow<PayrollWeek>[],
    attendance: (results[13].data ?? []) as ChildRow[],
    advances: (results[14].data ?? []) as PaymentRow[],
    salaryPayments: (results[15].data ?? []) as PaymentRow[],
    customers: (results[16].data ?? []) as SourceRow<CustomerRecord>[],
    documents: (results[17].data ?? []) as DocumentSourceRow[],
    documentLines: (results[18].data ?? []) as ChildRow[],
  });
}
