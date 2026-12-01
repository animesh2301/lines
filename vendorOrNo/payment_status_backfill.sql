/* Run once after deploying: fill AP_DataConversions.Payment_Status for
   records already linked in dbo.ap_dc_invoicePaymentStatus.
   (Payment_Status must hold up to 10 characters: 'In Review', 'Corrective'.) */
UPDATE dc
SET    dc.Payment_Status = x.status
FROM   dbo.AP_DataConversions dc
CROSS APPLY (SELECT TOP 1 s.status
             FROM   dbo.ap_dc_invoicePaymentStatus s
             WHERE  s.record_id = dc.RECORD_ID
             ORDER BY s.lastModifiedDateTime DESC) x;
