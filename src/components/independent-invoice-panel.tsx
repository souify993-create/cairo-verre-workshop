"use client";
import { useState } from "react";
import { independentInvoiceNumber } from "@/lib/independent-invoice";
import type { IndependentInvoiceRecord } from "@/lib/workshop-storage";

const money = (n: number) => new Intl.NumberFormat("fr-MA", { style: "currency", currency: "MAD", minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(n);
const esc = (value: string) => value.replace(/[&<>"]/g, ch => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[ch] || ch));
const today = () => { const now = new Date(); return `${now.getFullYear()}-${String(now.getMonth()+1).padStart(2,"0")}-${String(now.getDate()).padStart(2,"0")}`; };
const validDate = (value: string) => { const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value); if (!match) return false; const d = new Date(Number(match[1]),Number(match[2])-1,Number(match[3])); return d.getFullYear()===Number(match[1])&&d.getMonth()===Number(match[2])-1&&d.getDate()===Number(match[3]); };
type Props = { invoices: IndependentInvoiceRecord[]; onSave: (invoice: IndependentInvoiceRecord) => Promise<boolean> };
export function IndependentInvoicePanel({ invoices, onSave }: Props) {
  const [customer,setCustomer]=useState({name:"",phone:"",address:"",ice:"",taxId:""});
  const [total,setTotal]=useState(""); const [invoiceNumber,setInvoiceNumber]=useState(independentInvoiceNumber);
  const [editingId,setEditingId]=useState<string|null>(null); const [search,setSearch]=useState("");
  const [saving,setSaving]=useState(false); const [notice,setNotice]=useState(""); const [error,setError]=useState("");
  const [invoiceDate,setInvoiceDate]=useState(today);
  type ManualLine = {id:string; designation:string; dimensions:string; quantity:string; surface:string; unitPrice:string; amount:string};
  const emptyLine = ():ManualLine => ({id:crypto.randomUUID(),designation:"",dimensions:"",quantity:"",surface:"",unitPrice:"",amount:""});
  const [lines,setLines]=useState<ManualLine[]>([{id:"line-1",designation:"",dimensions:"",quantity:"",surface:"",unitPrice:"",amount:""}]);
  const totalTTC=Number(total); const totalHT=Math.round((totalTTC/1.2)*100)/100; const tva=Math.round((totalTTC-totalHT)*100)/100;
  const updateLine=(id:string,field:keyof Omit<ManualLine,"id">,value:string)=>setLines(current=>current.map(line=>line.id===id?{...line,[field]:value}:line));
  const encodeLine=(line:ManualLine)=>"__cv_manual_v1__"+JSON.stringify({designation:line.designation,dimensions:line.dimensions,quantity:line.quantity,surface:line.surface,unitPrice:line.unitPrice,amount:line.amount});
  const decodeLine=(line:IndependentInvoiceRecord["lines"][number]):ManualLine=>{try{if(line.label.startsWith("__cv_manual_v1__")){const v=JSON.parse(line.label.slice("__cv_manual_v1__".length));return{id:line.id,designation:String(v.designation||""),dimensions:String(v.dimensions||""),quantity:String(v.quantity||""),surface:String(v.surface||""),unitPrice:String(v.unitPrice||""),amount:String(v.amount||"")};}}catch{}return{id:line.id,designation:line.label,dimensions:line.widthMm>1||line.heightMm>1?`${line.widthMm/1000} × ${line.heightMm/1000} m`:"",quantity:line.quantity>1?String(line.quantity):"",surface:line.weight>1?String(line.weight):"",unitPrice:"",amount:line.amount>0?String(line.amount):""};};
  const lineText=(line:ManualLine)=>[line.designation,line.dimensions,line.quantity&&`Qté ${line.quantity}`,line.surface&&`Surface ${line.surface}`,line.unitPrice&&`PU ${line.unitPrice} DH`,line.amount&&`Montant ${line.amount} DH`].filter(Boolean).join(" · ");
  const validate=()=>{if(!customer.name.trim())return "Le nom du client est obligatoire.";if(!lines.length||lines.some(line=>!line.designation.trim()))return "Saisissez la désignation de chaque ligne.";if(!total.trim()||!Number.isFinite(totalTTC)||totalTTC<=0)return "Saisissez un montant TTC valide.";if(!validDate(invoiceDate))return "Choisissez une date de facture valide.";return "";};
  const print=()=>{const issue=validate();if(issue){setError(issue);return;}setError("");
    const win=window.open("","_blank","width=900,height=700");if(!win){setError("Autorisez les fenêtres contextuelles pour imprimer la facture.");return;}
    const date=new Date(invoiceDate+"T00:00:00").toLocaleDateString("fr-FR");
    const lineHtml=lines.map(line=>`<tr><td>${esc(line.designation||"—")}</td><td>${esc(line.dimensions||"—")}</td><td class="numeric">${esc(line.quantity||"—")}</td><td class="numeric">${esc(line.surface||"—")}</td><td class="numeric">${esc(line.unitPrice?line.unitPrice+" DH":"—")}</td><td class="numeric">${esc(line.amount?line.amount+" DH":"—")}</td></tr>`).join("");
    const logo=window.location.origin+"/technalliance-brand.svg";
    win.document.write(`<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Facture indépendante ${esc(invoiceNumber)}</title><style>
      *{box-sizing:border-box}@page{size:A4 portrait;margin:0}body{margin:0;font:10pt Arial,sans-serif;color:#203b78}.page{width:210mm;min-height:297mm;padding:12mm 15mm 14mm;margin:auto;display:flex;flex-direction:column;position:relative;background:#fff}.page:before{content:"";position:absolute;left:50%;top:48%;width:115mm;height:115mm;transform:translate(-50%,-50%);background:url(${window.location.origin}/technalliance-watermark.svg) center/contain no-repeat;opacity:.16;pointer-events:none}.page>*{position:relative;z-index:1}
      header{position:relative;display:block;padding:1mm 0 3mm;margin-top:2mm;border:0}header:before{content:"";position:absolute;top:-12mm;left:-15mm;width:calc(100% + 30mm);height:8mm;background:linear-gradient(90deg,#203b78 0 48%,#e4b63e 48% 100%);clip-path:polygon(0 0,100% 0,100% 72%,0 100%)}.brand{display:flex;align-items:flex-start}.brand img{display:block;width:184mm;height:34mm;object-fit:contain;object-position:left center}.company{display:none}
      .company strong{display:block;font-size:19pt;color:#203b78;letter-spacing:1px}.company span{font-size:8pt;color:#c99b2e;font-weight:bold}.company small{display:block;margin-top:2mm;font-size:8pt;line-height:1.5;color:#536b82}
      .title{text-align:right;margin-top:1mm}.title h1{margin:0;color:#203b78;font-size:16pt}.title strong{display:block;margin-top:1mm;font-size:10pt}
      .meta{display:grid;grid-template-columns:1fr 1fr;gap:5mm;margin:8mm 0;padding:5mm;background:#fff;border:1px solid #e4b63e}.meta label{display:block;color:#71839a;font-size:8pt;margin-bottom:2mm}.meta strong{font-size:10pt}
      h2{font-size:10pt;color:#203b78;border-bottom:1px solid #e4b63e;padding-bottom:2mm;margin:9mm 0 3mm}table{width:100%;border-collapse:collapse;table-layout:fixed;font-size:8pt}th{background:#203b78;color:#fff;font-size:7.5pt}th,td{border:1px solid #cbd9e7;padding:2.2mm 1.8mm;text-align:left;vertical-align:top;overflow-wrap:anywhere}th:nth-child(1){width:25%}th:nth-child(2){width:19%}th:nth-child(3){width:10%}th:nth-child(4){width:12%}th:nth-child(5){width:16%}th:nth-child(6){width:18%}.numeric{text-align:right;white-space:normal}
      .totals{margin:10mm 0 0 auto;width:75mm;border:1px solid #d7e4f1;padding:3mm}.totals div{display:flex;justify-content:space-between;padding:2mm}.grand{border-top:2px solid #e4b63e;color:#203b78;font-weight:bold;font-size:12pt}
      .document-footer{margin:auto -15mm -14mm;padding:7mm 15mm 4mm;min-height:25mm;background:linear-gradient(105deg,#203b78 0%,#203b78 68%,#e4b63e 68%,#e4b63e 100%);clip-path:polygon(0 12%,100% 0,100% 100%,0 100%);color:#fff;display:grid;grid-template-columns:1fr 2fr 1fr;align-items:end;gap:3mm;font-size:6.5pt;line-height:1.55}.document-footer span{display:block}.document-footer .legal-left{font-weight:bold}.document-footer .contact{text-align:center}.document-footer .legal-right{text-align:right;color:#203b78;font-weight:bold}
      @media print{.page{margin:0;page-break-after:always}.page:last-child{page-break-after:auto}}
    </style></head><body><main class="page"><header><div class="brand"><img src="${logo}" alt="TECHNALLIANCE SARL AU"><div class="company"><strong>TECHNALLIANCE SARL AU</strong><span>Solutions Verre, Aluminium & Promotion Immobilière</span></div></div><div class="title"><h1>FACTURE</h1><strong>${esc(invoiceNumber)}</strong><div>${date}</div></div></header>
      <section class="meta"><div><label>CLIENT</label><strong>${esc(customer.name)}</strong></div><div><label>TÉLÉPHONE</label><strong>${esc(customer.phone||"—")}</strong></div><div><label>ADRESSE</label><strong>${esc(customer.address||"—")}</strong></div><div><label>ICE / IF</label><strong>${esc([customer.ice&&"ICE : "+customer.ice,customer.taxId&&"IF : "+customer.taxId].filter(Boolean).join(" · ")||"—")}</strong></div></section>
      <h2>DÉSIGNATION</h2><table><thead><tr><th>Désignation</th><th>Dimensions</th><th>Quantité</th><th>Surface</th><th>PU (DH)</th><th>Montant (DH)</th></tr></thead><tbody>${lineHtml}</tbody></table>
      <section class="totals"><div><span>Total HT</span><strong>${money(totalHT)}</strong></div><div><span>TVA 20%</span><strong>${money(tva)}</strong></div><div class="grand"><span>Total TTC</span><strong>${money(totalTTC)}</strong></div></section><footer class="document-footer"><div class="legal-left"><span>ICE : 003896256000013</span><span>PATENTE : 33102246 · I.F : 71876280</span></div><div class="contact"><span>64, Rue Abdellah EL MEDIOUNI, étage 1, Apt N°2, Derb Omar, Casablanca</span><span>0521355165 · 0661486601</span></div><div class="legal-right"><span>R.C : 717907</span><span>C.N.S.S : 6765497</span></div></footer></main></body></html>`);
    win.document.close();win.focus();window.setTimeout(()=>{if(!win.closed)win.print();},250);
  };
  const reset=()=>{setCustomer({name:"",phone:"",address:"",ice:"",taxId:""});setTotal("");setInvoiceNumber(independentInvoiceNumber());setEditingId(null);setInvoiceDate(today());setLines([emptyLine()]);setError("");setNotice("");};
  const load=(invoice:IndependentInvoiceRecord)=>{setCustomer({...invoice.customer});setTotal(String(invoice.totalTTC));setInvoiceNumber(invoice.invoiceNumber);setInvoiceDate(invoice.invoiceDate);setLines(invoice.lines.map(decodeLine));setEditingId(invoice.id);setError("");setNotice("Facture chargée. Vous pouvez la modifier puis l’enregistrer ou l’imprimer.");window.scrollTo({top:0,behavior:"smooth"});};
  const save=async()=>{const issue=validate();setError(issue);setNotice("");if(issue)return;
    const previous=invoices.find(item=>item.id===editingId);let number=previous?.invoiceNumber||invoiceNumber;
    if(!previous&&invoices.some(item=>item.invoiceNumber===number)){do{number=independentInvoiceNumber();}while(invoices.some(item=>item.invoiceNumber===number));setInvoiceNumber(number);}
    const now=new Date().toISOString();
    // Keep the existing persisted line shape for backward compatibility; independent invoice lines are now free-form descriptions.
    const record:IndependentInvoiceRecord={id:previous?.id||crypto.randomUUID(),invoiceNumber:number,invoiceDate,customer:{name:customer.name.trim(),phone:customer.phone.trim(),address:customer.address.trim(),ice:customer.ice.trim(),taxId:customer.taxId.trim()},lines:lines.map(line=>({id:line.id,label:encodeLine(line),widthMm:1,heightMm:1,quantity:1,weight:1,amount:0})),totalTTC:Math.round(totalTTC*100)/100,createdAt:previous?.createdAt||now,updatedAt:now};
    setSaving(true);try{const ok=await onSave(record);if(ok){setEditingId(record.id);setInvoiceNumber(record.invoiceNumber);setNotice(`Facture ${record.invoiceNumber} enregistrée avec succès.`);}else setError("La facture n’a pas pu être enregistrée. Vérifiez la connexion puis réessayez.");}catch{setError("Erreur lors de l’enregistrement de la facture.");}finally{setSaving(false);}
  };
  const filtered=[...invoices].sort((a,b)=>b.createdAt.localeCompare(a.createdAt)).filter(item=>(item.invoiceNumber+" "+item.customer.name).toLocaleLowerCase("fr").includes(search.trim().toLocaleLowerCase("fr")));
  return <div className="content">
    <div className="intro"><div><h2>Facture indépendante</h2><p>Saisie manuelle des désignations et du montant TTC. Le calcul HT et TVA est automatique.</p></div></div>
    <section className="panel"><div className="panel-heading"><div><h3>Informations du client</h3><p>Ces informations apparaîtront uniquement sur le document imprimé.</p></div></div><div className="independent-invoice-grid">
      <label className="field"><span>Nom du client *</span><input value={customer.name} onChange={e=>setCustomer(v=>({...v,name:e.target.value}))}/></label>
      <label className="field"><span>Téléphone</span><input value={customer.phone} onChange={e=>setCustomer(v=>({...v,phone:e.target.value}))}/></label>
      <label className="field"><span>Adresse</span><input value={customer.address} onChange={e=>setCustomer(v=>({...v,address:e.target.value}))}/></label>
      <label className="field"><span>ICE</span><input value={customer.ice} onChange={e=>setCustomer(v=>({...v,ice:e.target.value}))}/></label>
      <label className="field"><span>IF</span><input value={customer.taxId} onChange={e=>setCustomer(v=>({...v,taxId:e.target.value}))}/></label>
    </div></section>
    <section className="panel"><div className="panel-heading"><div><h3>Référence et date de facture</h3><p>Le numéro est conservé lors des modifications.</p></div></div><div className="independent-invoice-grid">
      <label className="field"><span>Numéro de facture</span><input value={invoiceNumber} readOnly/></label><label className="field"><span>Date de facture *</span><input type="date" value={invoiceDate} onChange={e=>setInvoiceDate(e.target.value)}/></label>
    </div></section>
    <section className="panel"><div className="panel-heading"><div><h3>Désignations</h3></div><button className="add-btn" onClick={()=>setLines(current=>[...current,emptyLine()])}>+ Ajouter une ligne</button></div>
      {lines.map((line,index)=><div className="independent-invoice-line" key={line.id} style={{display:"grid",gridTemplateColumns:"repeat(auto-fit,minmax(130px,1fr))",gap:10,alignItems:"end",marginBottom:14}}>
        <label className="field"><span>Désignation *</span><input value={line.designation} onChange={e=>updateLine(line.id,"designation",e.target.value)} placeholder="Type de verre"/></label>
        <label className="field"><span>Dimensions</span><input value={line.dimensions} onChange={e=>updateLine(line.id,"dimensions",e.target.value)} placeholder="Dimensions"/></label>
        <label className="field"><span>Quantité</span><input value={line.quantity} onChange={e=>updateLine(line.id,"quantity",e.target.value)} placeholder="Quantité"/></label>
        <label className="field"><span>Surface</span><input value={line.surface} onChange={e=>updateLine(line.id,"surface",e.target.value)} placeholder="Surface"/></label>
        <label className="field"><span>PU (DH)</span><input value={line.unitPrice} onChange={e=>updateLine(line.id,"unitPrice",e.target.value)} placeholder="Prix unitaire"/></label>
        <label className="field"><span>Montant (DH)</span><input value={line.amount} onChange={e=>updateLine(line.id,"amount",e.target.value)} placeholder="Montant"/></label>
        {lines.length>1&&<button className="icon-btn danger" aria-label={"Supprimer la ligne "+(index+1)} onClick={()=>setLines(current=>current.filter(item=>item.id!==line.id))}>×</button>}
      </div>)}
    </section>
    <section className="panel"><div className="panel-heading"><div><h3>Récapitulatif de la facture</h3><p>Entrez uniquement le montant total TTC. Aucun calcul ou partage des montants entre les lignes.</p></div></div>
      <label className="field" style={{maxWidth:320}}><span>Total TTC (DH) *</span><input type="number" min="0.01" step="0.01" value={total} onChange={e=>setTotal(e.target.value)}/></label>
      {total.trim()&&Number.isFinite(totalTTC)&&totalTTC>0&&<div className="summary-divider"/>}
      {total.trim()&&Number.isFinite(totalTTC)&&totalTTC>0&&<><div className="summary-line"><span>Total HT</span><strong>{money(totalHT)}</strong></div><div className="summary-line"><span>TVA (20%)</span><strong>{money(tva)}</strong></div><div className="summary-line"><strong>Total TTC</strong><strong>{money(totalTTC)}</strong></div></>}
      {error&&<p role="alert" style={{color:"#b84d45",fontSize:12}}>{error}</p>}
      <div style={{display:"flex",gap:8,flexWrap:"wrap"}}><button className="save-btn" style={{flex:1}} onClick={save} disabled={saving}>{saving?"Enregistrement…":editingId?"Enregistrer les modifications":"Enregistrer la facture"}</button><button className="add-btn" type="button" onClick={print}>Imprimer la facture</button>{editingId&&<button className="add-btn" type="button" onClick={reset}>Nouvelle facture</button>}</div>
      {notice&&<p className="saved-note" role="status">{notice}</p>}<p className="local-note">Les factures sont sauvegardées dans l’espace partagé. Elles ne créent ni commande, ni paiement, ni mouvement de caisse, ni entrée de stock, et ne modifient pas les données clients.</p>
    </section>
    <section className="panel" style={{marginTop:18}}><div className="panel-heading"><div><h3>Liste des factures indépendantes</h3><p>{invoices.length} facture(s) enregistrée(s) · les plus récentes en premier</p></div></div>
      <label className="field" style={{maxWidth:420,marginBottom:14}}><span>Rechercher par numéro ou client</span><input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Ex. FA1234 ou nom du client"/></label>
      {filtered.length===0?<div className="empty-inline">{search?"Aucune facture ne correspond à cette recherche.":"Aucune facture indépendante enregistrée pour le moment."}</div>:<div style={{overflowX:"auto"}}><table style={{width:"100%",borderCollapse:"collapse",fontSize:12,minWidth:620}}><thead><tr>{["N° facture","Date","Client","Total TTC","Actions"].map(x=><th key={x} style={{textAlign:"left",padding:10,borderBottom:"1px solid #dce8f5"}}>{x}</th>)}</tr></thead><tbody>{filtered.map(invoice=><tr key={invoice.id} style={{borderBottom:"1px solid #edf2f7"}}><td style={{padding:10,fontWeight:700}}>{invoice.invoiceNumber}</td><td style={{padding:10}}>{new Date(invoice.invoiceDate+"T00:00:00").toLocaleDateString("fr-FR")}</td><td style={{padding:10}}>{invoice.customer.name}</td><td style={{padding:10,fontWeight:700}}>{money(invoice.totalTTC)}</td><td style={{padding:10}}><button className="add-btn" onClick={()=>load(invoice)}>Ouvrir</button></td></tr>)}</tbody></table></div>}
    </section>
  </div>;
}
