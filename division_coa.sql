/* ===========================================================================
   Duraserv - fill the BC ids on existing CF master rows (production)

     dbo.mst_divisions.id            <- bc.stg_dimensionValues.id
                                        (DIVISION dimension - its id per company
                                        is filled in below - code = DivisionValue)
     dbo.mst_divisions.locationId    <- bc.stg_locations.id
                                        (location code = DivisionValue - see STEP 1c)
     dbo.COA_Master_SAP.ACCOUNT_NUMBER <- bc.stg_accounts.id
                                        (account number = ACCOUNT_CODE)

   Only NULL values are filled; nothing else is changed. Safe to re-run.
   A code that appears more than once in BC for the same company takes the
   record with the latest lastModifiedDateTime.

   HOW TO RUN (SSMS): fill in the two DIVISION dimension ids (marked
   >>> FILL IN), then execute the whole file. STEP 1 shows previews; the
   updates in STEP 2 run inside a transaction that is ROLLED BACK unless you
   change @commit to 1. So: run once with @commit = 0, check the previews
   and the counts, then set @commit = 1 and run again.
   =========================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @commit    BIT = 0;        -- 0 = preview only, 1 = save the updates
DECLARE @client_id INT = 363;

-- BC company name -> CF company id
DECLARE @co TABLE (company_name NVARCHAR(200) PRIMARY KEY, cf_company INT NOT NULL);
INSERT INTO @co (company_name, cf_company)
SELECT company_name, company_id
FROM dbo.mst_company
WHERE client_id = @client_id AND company_id IN (889, 890);

-- >>> FILL IN: the id of the DIVISION dimension in each BC company
--     GET {base}/dimensions?$filter=code eq 'DIVISION'&$select=id,code
--     (A code such as 100 can also exist under COST CENTER - only values of
--     this dimension are used.)
DECLARE @div TABLE (cf_company INT PRIMARY KEY, dimensionId NVARCHAR(100));
INSERT INTO @div (cf_company, dimensionId) VALUES
    (889, N'<DIVISION dimension id - company 889>'),
    (890, N'<DIVISION dimension id - company 890>');

-- BC records, one per company + code (latest lastModifiedDateTime wins)
DECLARE @dim TABLE (cf_company INT, code NVARCHAR(100), id NVARCHAR(100));
INSERT INTO @dim (cf_company, code, id)
SELECT cf_company, code, id
FROM (SELECT co.cf_company, s.code, s.id,
             ROW_NUMBER() OVER (PARTITION BY co.cf_company, s.code
                                ORDER BY s.lastModifiedDateTime DESC) AS rn
      FROM bc.stg_dimensionValues s
      JOIN @co co ON co.company_name = s.company_name
      JOIN @div d ON d.cf_company = co.cf_company AND d.dimensionId = s.dimensionId) x
WHERE rn = 1;

DECLARE @loc TABLE (cf_company INT, code NVARCHAR(100), id NVARCHAR(100));
INSERT INTO @loc (cf_company, code, id)
SELECT cf_company, code, id
FROM (SELECT co.cf_company, s.code, s.id,
             ROW_NUMBER() OVER (PARTITION BY co.cf_company, s.code
                                ORDER BY s.lastModifiedDateTime DESC) AS rn
      FROM bc.stg_locations s
      JOIN @co co ON co.company_name = s.company_name) x
WHERE rn = 1;

DECLARE @acc TABLE (cf_company INT, number NVARCHAR(100), id NVARCHAR(100));
INSERT INTO @acc (cf_company, number, id)
SELECT cf_company, number, id
FROM (SELECT co.cf_company, s.number, s.id,
             ROW_NUMBER() OVER (PARTITION BY co.cf_company, s.number
                                ORDER BY s.lastModifiedDateTime DESC) AS rn
      FROM bc.stg_accounts s
      JOIN @co co ON co.company_name = s.company_name) x
WHERE rn = 1;


/* ===========================================================================
   STEP 1 - PREVIEWS (read only)
   =========================================================================== */

-- 1a. Company mapping and the DIVISION dimension per company.
--     dimension_values = values of that dimension in staging (0 = wrong id
--     or a typo); divisions_matched = mst_divisions rows whose DivisionValue
--     is one of them.
SELECT co.company_name, co.cf_company, d.dimensionId AS division_dimension_id,
       (SELECT COUNT(*) FROM bc.stg_dimensionValues s
        WHERE s.company_name = co.company_name AND s.dimensionId = d.dimensionId) AS dimension_values,
       (SELECT COUNT(*) FROM dbo.mst_divisions m
        JOIN @dim dv ON dv.cf_company = m.COMPANY_ID AND dv.code = m.DivisionValue
        WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID = co.cf_company) AS divisions_matched,
       (SELECT COUNT(*) FROM dbo.mst_divisions m
        WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID = co.cf_company) AS divisions_total
FROM @co co LEFT JOIN @div d ON d.cf_company = co.cf_company;

-- 1b. mst_divisions: what each NULL id / locationId would get
SELECT m.COMPANY_ID, m.UIDivision, m.DivisionValue,
       m.id         AS id_now,         dv.id AS id_new,
       m.locationId AS locationId_now, l.id  AS locationId_new
FROM dbo.mst_divisions m
LEFT JOIN @dim dv ON dv.cf_company = m.COMPANY_ID AND dv.code = m.DivisionValue
LEFT JOIN @loc l  ON l.cf_company  = m.COMPANY_ID AND l.code  = m.DivisionValue
WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID IN (889, 890)
  AND (m.id IS NULL OR m.locationId IS NULL)
ORDER BY m.COMPANY_ID, m.DivisionValue;

-- 1c. Does the location code really equal DivisionValue? Rows here are
--     divisions with NO location of that code. If most rows land here, the
--     location is matched on another column - change the @loc join in
--     STEP 2 (and 1b) to that column before committing.
SELECT m.COMPANY_ID, m.UIDivision, m.DivisionValue
FROM dbo.mst_divisions m
LEFT JOIN @loc l ON l.cf_company = m.COMPANY_ID AND l.code = m.DivisionValue
WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID IN (889, 890)
  AND m.locationId IS NULL AND l.id IS NULL;

-- 1d. COA_Master_SAP: codes with NO BC account of that number
SELECT c.COMPANY_ID, c.ACCOUNT_CODE
FROM dbo.COA_Master_SAP c
LEFT JOIN @acc a ON a.cf_company = c.COMPANY_ID AND a.number = c.ACCOUNT_CODE
WHERE c.CLIENT_ID = @client_id AND c.COMPANY_ID IN (889, 890)
  AND c.ACCOUNT_NUMBER IS NULL AND a.id IS NULL;


/* ===========================================================================
   STEP 2 - UPDATES (NULLs only), committed only when @commit = 1
   =========================================================================== */

BEGIN TRANSACTION;

UPDATE m SET m.id = dv.id
FROM dbo.mst_divisions m
JOIN @dim dv ON dv.cf_company = m.COMPANY_ID AND dv.code = m.DivisionValue
WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID IN (889, 890) AND m.id IS NULL;
PRINT CONCAT('mst_divisions.id filled: ', @@ROWCOUNT);

UPDATE m SET m.locationId = l.id
FROM dbo.mst_divisions m
JOIN @loc l ON l.cf_company = m.COMPANY_ID AND l.code = m.DivisionValue
WHERE m.CLIENT_ID = @client_id AND m.COMPANY_ID IN (889, 890) AND m.locationId IS NULL;
PRINT CONCAT('mst_divisions.locationId filled: ', @@ROWCOUNT);

UPDATE c SET c.ACCOUNT_NUMBER = a.id
FROM dbo.COA_Master_SAP c
JOIN @acc a ON a.cf_company = c.COMPANY_ID AND a.number = c.ACCOUNT_CODE
WHERE c.CLIENT_ID = @client_id AND c.COMPANY_ID IN (889, 890) AND c.ACCOUNT_NUMBER IS NULL;
PRINT CONCAT('COA_Master_SAP.ACCOUNT_NUMBER filled: ', @@ROWCOUNT);

-- still NULL after the updates (inside the transaction)
SELECT 'mst_divisions.id' AS col, COUNT(*) AS still_null FROM dbo.mst_divisions
WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890) AND id IS NULL
UNION ALL
SELECT 'mst_divisions.locationId', COUNT(*) FROM dbo.mst_divisions
WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890) AND locationId IS NULL
UNION ALL
SELECT 'COA_Master_SAP.ACCOUNT_NUMBER', COUNT(*) FROM dbo.COA_Master_SAP
WHERE CLIENT_ID = @client_id AND COMPANY_ID IN (889, 890) AND ACCOUNT_NUMBER IS NULL;

IF @commit = 1
BEGIN
    COMMIT TRANSACTION;
    PRINT 'Committed.';
END
ELSE
BEGIN
    ROLLBACK TRANSACTION;
    PRINT 'Rolled back (preview run). Set @commit = 1 to save.';
END
