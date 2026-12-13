/* ===========================================================================
   Duraserv - ONE-TIME historical load, bc staging -> ContinuFlow dbo tables
   Production ContinuFlow database.

   Loads, in this order (receipts copy vendorOrderNumber from the PO rows):
     PART 1  dbo.AP_DC_PurchaseOrder        <- bc.stg_purchaseOrders
                                               + bc.stg_POVendorOrderNumber
     PART 2  dbo.AP_DC_PurchaseOrderLines   <- bc.stg_purchaseOrderLines
                                               + bc.stg_items, bc.stg_locations
     PART 3  dbo.AP_DC_PurchaseReceipts     <- bc.stg_purchaseReceipts
                                               (+ vendorOrderNumber from PART 1)
     PART 4  dbo.AP_DC_PurchaseReceiptLines <- bc.stg_purchaseReceiptLines
                                               + bc.stg_purchaseReceiptLineDimensions
     PART 5  dbo.ap_dc_invoicePaymentStatus <- bc.stg_purchaseInvoices
   dbo.Mst_Vendors is already loaded and is not touched.

   The column mapping is the same as the function app's (cf_direct.py), so
   historical rows look exactly like the rows the integration writes later.

   Safe to re-run: each INSERT skips rows whose key is already in the target
   table (e.g. written by the integration since it was switched on).
   Nothing is updated or deleted.

   HOW TO RUN (SSMS)
     1. Select from the top of the file down to the end of PART 0 and
        execute: the header declares @client_id / @co, which every part
        needs. Fix anything PART 0 reports.
     2. When PART 0 is clean, execute the whole file. Each part prints how
        many rows it inserted; PART 6 shows the reconciliation.
     Staging rows duplicated by a reload are loaded once.
   =========================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

-- CF client and companies in scope; BC company name -> CF COMPANY_ID
DECLARE @client_id INT = 363;
DECLARE @co TABLE (company_name NVARCHAR(200) PRIMARY KEY, cf_company INT NOT NULL);
INSERT INTO @co (company_name, cf_company)
SELECT company_name, company_id
FROM dbo.mst_company
WHERE client_id = @client_id AND company_id IN (889, 890);


/* ===========================================================================
   PART 0 - PRE-CHECKS (read only). Expect every result set to be EMPTY
   except the first, which should list both companies.
   =========================================================================== */

-- 0a. The company mapping (should show 889 and 890 with their BC names)
SELECT * FROM @co;

-- 0b. Staging company names with no CF company (rows of these are skipped)
SELECT DISTINCT 'stg_purchaseOrders' AS tbl, s.company_name
FROM bc.stg_purchaseOrders s WHERE s.company_name NOT IN (SELECT company_name FROM @co)
UNION SELECT DISTINCT 'stg_purchaseReceipts', s.company_name
FROM bc.stg_purchaseReceipts s WHERE s.company_name NOT IN (SELECT company_name FROM @co)
UNION SELECT DISTINCT 'stg_purchaseInvoices', s.company_name
FROM bc.stg_purchaseInvoices s WHERE s.company_name NOT IN (SELECT company_name FROM @co);

-- 0c. Staging columns this script reads that are missing
SELECT e.tbl, e.col AS missing_column
FROM (VALUES
  ('stg_purchaseOrders','company_name'),('stg_purchaseOrders','id'),('stg_purchaseOrders','number'),
  ('stg_purchaseOrders','vendorNumber'),('stg_purchaseOrders','vendorName'),
  ('stg_purchaseOrders','buyFromAddressLine1'),('stg_purchaseOrders','buyFromAddressLine2'),
  ('stg_purchaseOrders','buyFromCity'),('stg_purchaseOrders','buyFromState'),
  ('stg_purchaseOrders','buyFromPostCode'),('stg_purchaseOrders','buyFromCountry'),
  ('stg_purchaseOrders','purchaser'),('stg_purchaseOrders','shipToName'),
  ('stg_purchaseOrders','orderDate'),('stg_purchaseOrders','postingDate'),
  ('stg_purchaseOrders','requestedReceiptDate'),('stg_purchaseOrders','currencyCode'),
  ('stg_purchaseOrders','shipToAddressLine1'),('stg_purchaseOrders','shipToAddressLine2'),
  ('stg_purchaseOrders','shipToCity'),('stg_purchaseOrders','shipToState'),
  ('stg_purchaseOrders','shipToPostCode'),('stg_purchaseOrders','shipToCountry'),
  ('stg_purchaseOrders','payToAddressLine1'),('stg_purchaseOrders','payToAddressLine2'),
  ('stg_purchaseOrders','payToCity'),('stg_purchaseOrders','payToState'),
  ('stg_purchaseOrders','payToPostCode'),('stg_purchaseOrders','payToCountry'),
  ('stg_purchaseOrders','shortcutDimension1Code'),('stg_purchaseOrders','shortcutDimension2Code'),
  ('stg_purchaseOrders','totalTaxAmount'),('stg_purchaseOrders','discountAmount'),
  ('stg_purchaseOrders','totalAmountExcludingTax'),('stg_purchaseOrders','totalAmountIncludingTax'),
  ('stg_purchaseOrders','status'),('stg_purchaseOrders','lastModifiedDateTime'),
  ('stg_POVendorOrderNumber','company_name'),('stg_POVendorOrderNumber','id'),
  ('stg_POVendorOrderNumber','vendorOrderNumber'),
  ('stg_purchaseOrderLines','company_name'),('stg_purchaseOrderLines','id'),
  ('stg_purchaseOrderLines','documentId'),('stg_purchaseOrderLines','lineObjectNumber'),
  ('stg_purchaseOrderLines','itemId'),('stg_purchaseOrderLines','description'),
  ('stg_purchaseOrderLines','description2'),('stg_purchaseOrderLines','unitOfMeasureCode'),
  ('stg_purchaseOrderLines','quantity'),('stg_purchaseOrderLines','receivedQuantity'),
  ('stg_purchaseOrderLines','invoicedQuantity'),('stg_purchaseOrderLines','directUnitCost'),
  ('stg_purchaseOrderLines','discountPercent'),('stg_purchaseOrderLines','discountAmount'),
  ('stg_purchaseOrderLines','taxCode'),('stg_purchaseOrderLines','totalTaxAmount'),
  ('stg_purchaseOrderLines','locationId'),('stg_purchaseOrderLines','expectedReceiptDate'),
  ('stg_items','id'),('stg_items','number'),('stg_items','type'),('stg_items','itemCategoryCode'),
  ('stg_locations','id'),('stg_locations','code'),
  ('stg_purchaseReceipts','company_name'),('stg_purchaseReceipts','id'),
  ('stg_purchaseReceipts','buyFromAddressLine1'),('stg_purchaseReceipts','buyFromAddressLine2'),
  ('stg_purchaseReceipts','buyFromCity'),('stg_purchaseReceipts','buyFromCountry'),
  ('stg_purchaseReceipts','buyFromPostCode'),('stg_purchaseReceipts','buyFromState'),
  ('stg_purchaseReceipts','currencyCode'),('stg_purchaseReceipts','dueDate'),
  ('stg_purchaseReceipts','invoiceDate'),('stg_purchaseReceipts','number'),
  ('stg_purchaseReceipts','orderNumber'),('stg_purchaseReceipts','payToAddressLine1'),
  ('stg_purchaseReceipts','payToAddressLine2'),('stg_purchaseReceipts','payToCity'),
  ('stg_purchaseReceipts','payToContact'),('stg_purchaseReceipts','payToCountry'),
  ('stg_purchaseReceipts','payToName'),('stg_purchaseReceipts','payToPostCode'),
  ('stg_purchaseReceipts','payToState'),('stg_purchaseReceipts','payToVendorNumber'),
  ('stg_purchaseReceipts','postingDate'),('stg_purchaseReceipts','shipToAddressLine1'),
  ('stg_purchaseReceipts','shipToAddressLine2'),('stg_purchaseReceipts','shipToCity'),
  ('stg_purchaseReceipts','shipToContact'),('stg_purchaseReceipts','shipToCountry'),
  ('stg_purchaseReceipts','shipToName'),('stg_purchaseReceipts','shipToPostCode'),
  ('stg_purchaseReceipts','shipToState'),('stg_purchaseReceipts','vendorName'),
  ('stg_purchaseReceipts','vendorNumber'),('stg_purchaseReceipts','lastModifiedDateTime'),
  ('stg_purchaseReceiptLines','company_name'),('stg_purchaseReceiptLines','id'),
  ('stg_purchaseReceiptLines','description'),('stg_purchaseReceiptLines','description2'),
  ('stg_purchaseReceiptLines','discountPercent'),('stg_purchaseReceiptLines','documentId'),
  ('stg_purchaseReceiptLines','expectedReceiptDate'),('stg_purchaseReceiptLines','lineObjectNumber'),
  ('stg_purchaseReceiptLines','lineType'),('stg_purchaseReceiptLines','quantity'),
  ('stg_purchaseReceiptLines','sequence'),('stg_purchaseReceiptLines','taxPercent'),
  ('stg_purchaseReceiptLines','unitCost'),('stg_purchaseReceiptLines','unitOfMeasureCode'),
  ('stg_purchaseReceiptLineDimensions','company_name'),('stg_purchaseReceiptLineDimensions','lineId'),
  ('stg_purchaseReceiptLineDimensions','costCenter'),('stg_purchaseReceiptLineDimensions','division'),
  ('stg_purchaseInvoices','company_name'),('stg_purchaseInvoices','id'),
  ('stg_purchaseInvoices','number'),('stg_purchaseInvoices','orderId'),
  ('stg_purchaseInvoices','orderNumber'),('stg_purchaseInvoices','status'),
  ('stg_purchaseInvoices','lastModifiedDateTime')
) AS e(tbl, col)
WHERE COL_LENGTH('bc.' + e.tbl, e.col) IS NULL;

-- 0d. Rows already in the targets (written by the integration since it was
--     switched on). Not a problem: they are skipped, not duplicated.
SELECT 'AP_DC_PurchaseOrder' AS tbl, COUNT(*) AS rows_now FROM dbo.AP_DC_PurchaseOrder WHERE CompanyCode IN (889, 890)
UNION ALL SELECT 'AP_DC_PurchaseOrderLines', COUNT(*) FROM dbo.AP_DC_PurchaseOrderLines WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890)
UNION ALL SELECT 'AP_DC_PurchaseReceipts', COUNT(*) FROM dbo.AP_DC_PurchaseReceipts WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890)
UNION ALL SELECT 'AP_DC_PurchaseReceiptLines', COUNT(*) FROM dbo.AP_DC_PurchaseReceiptLines WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890)
UNION ALL SELECT 'ap_dc_invoicePaymentStatus', COUNT(*) FROM dbo.ap_dc_invoicePaymentStatus WHERE company_id IN (889, 890);


/* ===========================================================================
   PART 1 - Purchase order headers
   =========================================================================== */

INSERT INTO dbo.AP_DC_PurchaseOrder
    (CompanyCode, POInternalID, POnumber, vendorNumber, vendorName,
     vendorAddressCode, BuyerPurchaserCode, BuyerPurchaserName, PODate,
     postingDate, requestedReceiptDate, currencyCode, PaymentTerms,
     PaymentMethod, ShiptoLocation, BilltoLocation, Dimension1, Dimension2,
     TaxAmount, DiscountAmount, SubtotalAmount, TotalAmount, DocumentStatus,
     vendorOrderNumber, CreatedBy, CreatedDate, ModifiedBy, ModifiedDate)
SELECT
    co.cf_company, p.id, p.number, p.vendorNumber, p.vendorName,
    CONCAT_WS(', ', p.buyFromAddressLine1, p.buyFromAddressLine2, p.buyFromCity,
              p.buyFromState, p.buyFromPostCode, p.buyFromCountry),
    p.purchaser, p.shipToName, p.orderDate,
    p.postingDate, p.requestedReceiptDate, p.currencyCode, NULL,
    NULL,
    CONCAT_WS(', ', p.shipToAddressLine1, p.shipToAddressLine2, p.shipToCity,
              p.shipToState, p.shipToPostCode, p.shipToCountry),
    CONCAT_WS(', ', p.payToAddressLine1, p.payToAddressLine2, p.payToCity,
              p.payToState, p.payToPostCode, p.payToCountry),
    p.shortcutDimension1Code, p.shortcutDimension2Code,
    TRY_CONVERT(DECIMAL(38, 10), p.totalTaxAmount),
    TRY_CONVERT(DECIMAL(38, 10), p.discountAmount),
    TRY_CONVERT(DECIMAL(38, 10), p.totalAmountExcludingTax),
    TRY_CONVERT(DECIMAL(38, 10), p.totalAmountIncludingTax),
    p.status,
    v.vendorOrderNumber,
    1, TRY_CONVERT(DATETIME2(0), LEFT(p.lastModifiedDateTime, 19), 126),
    1, TRY_CONVERT(DATETIME2(0), LEFT(p.lastModifiedDateTime, 19), 126)
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY company_name, id
                                   ORDER BY lastModifiedDateTime DESC) AS rn
      FROM bc.stg_purchaseOrders) p
JOIN @co co ON co.company_name = p.company_name
LEFT JOIN (SELECT company_name, id, MAX(vendorOrderNumber) AS vendorOrderNumber
           FROM bc.stg_POVendorOrderNumber
           WHERE vendorOrderNumber IS NOT NULL
           GROUP BY company_name, id) v
       ON v.id = p.id AND v.company_name = p.company_name
WHERE p.rn = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.AP_DC_PurchaseOrder t
                  WHERE t.CompanyCode = co.cf_company AND t.POInternalID = p.id);

PRINT CONCAT('PART 1 PO headers inserted: ', @@ROWCOUNT);


/* ===========================================================================
   PART 2 - Purchase order lines
   =========================================================================== */

INSERT INTO dbo.AP_DC_PurchaseOrderLines
    (CLIENT_ID, COMPANY_ID, POInternalID, PONumber, LineNumber, ItemNumber,
     ItemDescription, ExtendedDescription, ItemType, Category, UOM,
     OrderedQuantity, ReceivedQuantity, InvoicedQuantity, UnitCost,
     LineDiscountPercent, LineDiscountAmount, taxCode, TaxAmount,
     LocationCode, Dimension1, Dimension2, expectedReceiptDate)
SELECT
    @client_id, co.cf_company, l.id, p.number, l.lineObjectNumber, i.number,
    l.description, l.description2, i.type, i.itemCategoryCode, l.unitOfMeasureCode,
    TRY_CONVERT(DECIMAL(38, 10), l.quantity),
    TRY_CONVERT(DECIMAL(38, 10), l.receivedQuantity),
    TRY_CONVERT(DECIMAL(38, 10), l.invoicedQuantity),
    TRY_CONVERT(DECIMAL(38, 10), l.directUnitCost),
    TRY_CONVERT(DECIMAL(38, 10), l.discountPercent),
    TRY_CONVERT(DECIMAL(38, 10), l.discountAmount),
    l.taxCode,
    TRY_CONVERT(DECIMAL(38, 10), l.totalTaxAmount),
    loc.code,
    p.shortcutDimension1Code, p.shortcutDimension2Code,   -- the PO's codes, as the app does
    l.expectedReceiptDate
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY company_name, id
                                   ORDER BY (SELECT NULL)) AS rn
      FROM bc.stg_purchaseOrderLines) l
JOIN @co co ON co.company_name = l.company_name
JOIN (SELECT company_name, id, MAX(number) AS number,
             MAX(shortcutDimension1Code) AS shortcutDimension1Code,
             MAX(shortcutDimension2Code) AS shortcutDimension2Code
      FROM bc.stg_purchaseOrders
      GROUP BY company_name, id) p
     ON p.id = l.documentId AND p.company_name = l.company_name
LEFT JOIN (SELECT id, MAX(number) AS number, MAX(type) AS type,
                  MAX(itemCategoryCode) AS itemCategoryCode
           FROM bc.stg_items GROUP BY id) i
       ON i.id = l.itemId
LEFT JOIN (SELECT id, MAX(code) AS code
           FROM bc.stg_locations GROUP BY id) loc
       ON loc.id = l.locationId
WHERE l.rn = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.AP_DC_PurchaseOrderLines t
                  WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company
                    AND t.POInternalID = l.id);

PRINT CONCAT('PART 2 PO lines inserted: ', @@ROWCOUNT);


/* ===========================================================================
   PART 3 - Purchase receipt headers
   vendorOrderNumber comes from the receipt's PO (loaded in PART 1). A receipt
   whose PO is no longer in BC gets none - same as the integration.
   =========================================================================== */

INSERT INTO dbo.AP_DC_PurchaseReceipts
    (CLIENT_ID, COMPANY_ID, id,
     buyFromAddressLine1, buyFromAddressLine2, buyFromCity, buyFromCountry,
     buyFromPostCode, buyFromState, currencyCode, dueDate, invoiceDate, number,
     orderNumber, payToAddressLine1, payToAddressLine2, payToCity, payToContact,
     payToCountry, payToName, payToPostCode, payToState, payToVendorNumber,
     postingDate, shipToAddressLine1, shipToAddressLine2, shipToCity,
     shipToContact, shipToCountry, shipToName, shipToPostCode, shipToState,
     vendorName, vendorNumber, lastModifiedDateTime, vendorOrderNumber)
SELECT
    @client_id, co.cf_company, r.id,
    r.buyFromAddressLine1, r.buyFromAddressLine2, r.buyFromCity, r.buyFromCountry,
    r.buyFromPostCode, r.buyFromState, r.currencyCode, r.dueDate, r.invoiceDate, r.number,
    r.orderNumber, r.payToAddressLine1, r.payToAddressLine2, r.payToCity, r.payToContact,
    r.payToCountry, r.payToName, r.payToPostCode, r.payToState, r.payToVendorNumber,
    r.postingDate, r.shipToAddressLine1, r.shipToAddressLine2, r.shipToCity,
    r.shipToContact, r.shipToCountry, r.shipToName, r.shipToPostCode, r.shipToState,
    r.vendorName, r.vendorNumber,
    TRY_CONVERT(DATETIME2(0), LEFT(r.lastModifiedDateTime, 19), 126),
    po.vendorOrderNumber
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY company_name, id
                                   ORDER BY lastModifiedDateTime DESC) AS rn
      FROM bc.stg_purchaseReceipts) r
JOIN @co co ON co.company_name = r.company_name
LEFT JOIN (SELECT CompanyCode, POnumber, MAX(vendorOrderNumber) AS vendorOrderNumber
           FROM dbo.AP_DC_PurchaseOrder
           WHERE vendorOrderNumber IS NOT NULL
           GROUP BY CompanyCode, POnumber) po
       ON po.CompanyCode = co.cf_company AND po.POnumber = r.orderNumber
WHERE r.rn = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.AP_DC_PurchaseReceipts t
                  WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company
                    AND t.id = r.id);

PRINT CONCAT('PART 3 receipt headers inserted: ', @@ROWCOUNT);


/* ===========================================================================
   PART 4 - Purchase receipt lines, with Division / Cost Center
   =========================================================================== */

INSERT INTO dbo.AP_DC_PurchaseReceiptLines
    (CLIENT_ID, COMPANY_ID, id,
     description, description2, discountPercent, documentId,
     expectedReceiptDate, lineObjectNumber, lineType, quantity, sequence,
     taxPercent, unitCost, unitOfMeasureCode, Division, Cost_Center)
SELECT
    @client_id, co.cf_company, l.id,
    l.description, l.description2,
    TRY_CONVERT(DECIMAL(38, 10), l.discountPercent),
    l.documentId, l.expectedReceiptDate, l.lineObjectNumber, l.lineType,
    TRY_CONVERT(DECIMAL(38, 10), l.quantity),
    TRY_CONVERT(DECIMAL(38, 10), l.sequence),
    TRY_CONVERT(DECIMAL(38, 10), l.taxPercent),
    TRY_CONVERT(DECIMAL(38, 10), l.unitCost),
    l.unitOfMeasureCode,
    d.division, d.costCenter
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY company_name, id
                                   ORDER BY (SELECT NULL)) AS rn
      FROM bc.stg_purchaseReceiptLines) l
JOIN @co co ON co.company_name = l.company_name
LEFT JOIN (SELECT company_name, lineId, MAX(division) AS division,
                  MAX(costCenter) AS costCenter
           FROM bc.stg_purchaseReceiptLineDimensions
           GROUP BY company_name, lineId) d
       ON d.lineId = l.id AND d.company_name = l.company_name
WHERE l.rn = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.AP_DC_PurchaseReceiptLines t
                  WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company
                    AND t.id = l.id);

PRINT CONCAT('PART 4 receipt lines inserted: ', @@ROWCOUNT);


/* ===========================================================================
   PART 5 - Invoice payment status (no record_id: the integration has not
   created any invoices yet; it links its own invoices as it creates them)
   =========================================================================== */

INSERT INTO dbo.ap_dc_invoicePaymentStatus
    (client_id, company_id, id, number, orderId, orderNumber, status,
     lastModifiedDateTime, record_id)
SELECT
    @client_id, co.cf_company, p.id, p.number, p.orderId, p.orderNumber, p.status,
    p.lastModifiedDateTime, NULL
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY company_name, id
                                   ORDER BY lastModifiedDateTime DESC) AS rn
      FROM bc.stg_purchaseInvoices) p
JOIN @co co ON co.company_name = p.company_name
WHERE p.rn = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.ap_dc_invoicePaymentStatus t
                  WHERE t.company_id = co.cf_company AND t.id = p.id);

PRINT CONCAT('PART 5 invoice status rows inserted: ', @@ROWCOUNT);


/* ===========================================================================
   PART 6 - RECONCILIATION: staging vs dbo, per company. Differences should be
   0 (or explained: rows the integration added since go-live, or staging
   rows with an unmapped company - see PART 0b).
   =========================================================================== */

SELECT co.cf_company, 'PO headers' AS obj,
  (SELECT COUNT(*) FROM bc.stg_purchaseOrders s WHERE s.company_name = co.company_name) AS staging,
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseOrder t WHERE t.CompanyCode = co.cf_company) AS dbo_rows
FROM @co co
UNION ALL
SELECT co.cf_company, 'PO lines',
  (SELECT COUNT(*) FROM bc.stg_purchaseOrderLines s WHERE s.company_name = co.company_name),
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseOrderLines t WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company)
FROM @co co
UNION ALL
SELECT co.cf_company, 'Receipt headers',
  (SELECT COUNT(*) FROM bc.stg_purchaseReceipts s WHERE s.company_name = co.company_name),
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseReceipts t WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company)
FROM @co co
UNION ALL
SELECT co.cf_company, 'Receipt lines',
  (SELECT COUNT(*) FROM bc.stg_purchaseReceiptLines s WHERE s.company_name = co.company_name),
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseReceiptLines t WHERE t.CLIENT_ID = @client_id AND t.COMPANY_ID = co.cf_company)
FROM @co co
UNION ALL
SELECT co.cf_company, 'Receipt lines with a dimension',
  (SELECT COUNT(*) FROM bc.stg_purchaseReceiptLineDimensions s
   WHERE s.company_name = co.company_name AND (s.division IS NOT NULL OR s.costCenter IS NOT NULL)),
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseReceiptLines t WHERE t.CLIENT_ID = @client_id
     AND t.COMPANY_ID = co.cf_company AND (t.Division IS NOT NULL OR t.Cost_Center IS NOT NULL))
FROM @co co
UNION ALL
SELECT co.cf_company, 'Receipts with vendorOrderNumber', NULL,
  (SELECT COUNT(*) FROM dbo.AP_DC_PurchaseReceipts t WHERE t.CLIENT_ID = @client_id
     AND t.COMPANY_ID = co.cf_company AND t.vendorOrderNumber IS NOT NULL)
FROM @co co
UNION ALL
SELECT co.cf_company, 'Invoice status',
  (SELECT COUNT(*) FROM bc.stg_purchaseInvoices s WHERE s.company_name = co.company_name),
  (SELECT COUNT(*) FROM dbo.ap_dc_invoicePaymentStatus t WHERE t.company_id = co.cf_company)
FROM @co co
ORDER BY 1, 2;
