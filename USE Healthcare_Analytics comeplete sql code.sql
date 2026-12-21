-- Check the SQL Server instance name, current database,-- and currently connected user.
SELECT
    @@SERVERNAME AS Server_Name,
    DB_NAME() AS Current_Database,
    SYSTEM_USER AS Connected_User;-- Create the database for the Healthcare Analytics project.
CREATE DATABASE Healthcare_Analytics;-- Switch the current database context.
USE Healthcare_Analytics;-- Verify that the new database is active.
SELECT DB_NAME() AS Current_Database;

-- Bronze stores raw data imported from source files.
CREATE SCHEMA Bronze;-- Silver stores cleaned and standardized data.
CREATE SCHEMA Silver;-- Gold stores business-ready facts, dimensions and aggregates.
CREATE SCHEMA Gold;-- Verify that all three schemas exist.
SELECT name
FROM sys.schemas
WHERE name IN ('Bronze', 'Silver', 'Gold');


-- Import the raw Claims Header CSV into the Bronze table.-- FIRSTROW = 2 skips the header row.-- FORMAT = 'CSV' identifies the file format.-- FIELDQUOTE handles values enclosed in double quotes.-- FIELDTERMINATOR identifies comma-separated columns.-- CODEPAGE = '65001' supports UTF-8 text.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Claims_Header
FROM 'C:\SQLData\Bronze_Claims_Header.csv'
WITH (
    FORMAT = 'CSV',
    FIRSTROW = 2,
    FIELDQUOTE = '"',
    FIELDTERMINATOR = ',',
    CODEPAGE = '65001'
);



-- Import raw Denials data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Denials
FROM 'C:\SQLData\Messy_Denials.csv'
WITH (
    FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
    FIELDTERMINATOR = ',', CODEPAGE = '65001'
);-- Import raw Members data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Members
FROM 'C:\SQLData\Messy_Members.csv'
WITH (
    FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
    FIELDTERMINATOR = ',', CODEPAGE = '65001'
);-- Import raw Payments data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Payments
FROM 'C:\SQLData\Messy_Payments.csv'
WITH (
    FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
    FIELDTERMINATOR = ',', CODEPAGE = '65001'
);-- Import raw Providers data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Providers
FROM 'C:\SQLData\Messy_Providers.csv'
WITH (
    FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
    FIELDTERMINATOR = ',', CODEPAGE = '65001'
);


-- Count raw member records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Members;-- Count raw payment records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Payments;-- Count raw denial records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Denials;-- Display row counts for all five Bronze tables in one result.
USE Healthcare_Analytics;
SELECT 'Claims' AS Table_Name, COUNT(*) AS Total_Rows
FROM Bronze.Bronze_Claims_Header
UNION ALL
SELECT 'Denials', COUNT(*)
FROM Bronze.Bronze_Denials
UNION ALL
SELECT 'Members', COUNT(*)
FROM Bronze.Bronze_Members
UNION ALL
SELECT 'Payments', COUNT(*)
FROM Bronze.Bronze_Payments
UNION ALL
SELECT 'Providers', COUNT(*)
FROM Bronze.Bronze_Providers;


USE Healthcare_Analytics;



/* ============================================================
BRONZE / SILVER VALIDATION AND SILVER TRANSFORMATIONS
============================================================ */
-- Confirm the active SQL Server, database, and login.
SELECT
@@SERVERNAME AS Server_Name,
DB_NAME() AS Current_Database,
SYSTEM_USER AS Connected_User;

-- Confirm the active database.
SELECT DB_NAME() AS Current_Database;

-- Confirm Silver.Denials row count.
SELECT COUNT(*) AS Silver_Denials
FROM Silver.Denials;

-- Inspect Silver.Denials columns.
SELECT
COLUMN_NAME,
DATA_TYPE,
CHARACTER_MAXIMUM_LENGTH,
IS_NULLABLE
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Silver'
AND TABLE_NAME = 'Denials'
ORDER BY ORDINAL_POSITION;

-- Inspect provider source columns.
-- The Bronze source column shown in the supplied query is "Speciality".
SELECT
COLUMN_NAME,
DATA_TYPE,
CHARACTER_MAXIMUM_LENGTH
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Bronze'
AND TABLE_NAME = 'Bronze_Providers'
ORDER BY ORDINAL_POSITION;

-- Sample provider records.
SELECT TOP (10)
Provider_ID,
Speciality AS Specialty,
NPI
FROM Bronze.Bronze_Providers;

-- Preview claim-header records after basic text standardisation.
SELECT TOP (100)
UPPER(TRIM(Claim_ID)) AS Claim_ID,
UPPER(TRIM(Member_ID)) AS Member_ID,
UPPER(TRIM(Provider_ID)) AS Provider_ID,
UPPER(TRIM(Payer)) AS Payer,
UPPER(TRIM(Specialty)) AS Specialty,
TRIM(Billed_Amount) AS Billed_Amount,
UPPER(TRIM(Claim_Status)) AS Claim_Status,
TRIM(Service_Date) AS Service_Date
FROM Bronze.Bronze_Claims_Header;

-- Inspect Bronze claim-header column definitions.
SELECT
COLUMN_NAME,
DATA_TYPE,
CHARACTER_MAXIMUM_LENGTH,
IS_NULLABLE
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Bronze'
AND TABLE_NAME = 'Bronze_Claims_Header'
ORDER BY ORDINAL_POSITION;

-- Preview raw payment records.
SELECT TOP (20)
Claim_ID,
Paid_Amount
FROM Bronze.Bronze_Payments;

-- Check missing and valid payment claim IDs.
SELECT
COUNT(*) AS Total_Records,
SUM(CASE
WHEN Claim_ID IS NULL OR TRIM(Claim_ID) = ''
THEN 1 ELSE 0
END) AS Missing_Claim_IDs,
SUM(CASE
WHEN Claim_ID IS NOT NULL AND TRIM(Claim_ID) <> ''
THEN 1 ELSE 0
END) AS Valid_Claim_IDs
FROM Bronze.Bronze_Payments;

-- Preview cleaned billed amounts before loading/using Silver.
WITH Cleaned_Amounts AS
(
SELECT
Claim_ID,
Billed_Amount,
TRY_CONVERT
(
DECIMAL(18,2),
CASE
WHEN TRIM(Billed_Amount) LIKE '(%)'
THEN '-' + REPLACE(REPLACE(REPLACE(REPLACE(
TRIM(Billed_Amount), '(', ''), ')', ''), ',', ''), '$', '')
ELSE REPLACE(REPLACE(TRIM(Billed_Amount), '$', ''), ',', '')
END
) AS Clean_Billed_Amount
FROM Bronze.Bronze_Claims_Header
)
SELECT TOP (100) *
FROM Cleaned_Amounts;

-- Inspect raw provider specialty values in Bronze.
SELECT TOP (100)
Provider_ID,
Speciality AS Specialty,
NPI
FROM Bronze.Bronze_Providers;

-- Check claim IDs in Silver that have conflicting billed amounts.
SELECT COUNT(*) AS Claims_With_Conflicting_Amounts
FROM
(
SELECT UPPER(TRIM(Claim_ID)) AS Claim_ID
FROM Silver.Claims_Header
WHERE NULLIF(TRIM(Claim_ID), '') IS NOT NULL
GROUP BY UPPER(TRIM(Claim_ID))
HAVING COUNT(DISTINCT Clean_Billed_Amount) > 1
) AS Conflicts;

-- Inspect generated UNKNOWN claim IDs in Silver.
SELECT
Claim_ID,
COUNT(*) AS Total_Records
FROM Silver.Claims_Header
WHERE UPPER(TRIM(Claim_ID)) LIKE 'UNKNOWN%'
GROUP BY Claim_ID
ORDER BY Total_Records DESC;

/* ============================================================
SILVER.PAYMENTS
IMPORTANT:
Do not deduplicate by Claim_ID + Paid_Amount. Two legitimate
payment transactions can have the same claim and amount.
This table preserves every valid payment row. If a unique
Payment_ID exists, use it to remove true duplicate transactions.
============================================================ */
DROP TABLE IF EXISTS Silver.Payments;

WITH Cleaned_Payments AS
(
SELECT
CAST(NULLIF(UPPER(TRIM(Claim_ID)), '') AS VARCHAR(50)) AS Claim_ID,
TRY_CONVERT
(
DECIMAL(18,2),
CASE
WHEN TRIM(Paid_Amount) LIKE '(%)'
THEN '-' + REPLACE(REPLACE(REPLACE(REPLACE(
TRIM(Paid_Amount), '(', ''), ')', ''), ',', ''), '$', '')
ELSE REPLACE(REPLACE(TRIM(Paid_Amount), '$', ''), ',', '')
END
) AS Paid_Amount
FROM Bronze.Bronze_Payments
)
SELECT
Claim_ID,
Paid_Amount
INTO Silver.Payments
FROM Cleaned_Payments
WHERE Claim_ID IS NOT NULL;

-- Validate the Silver payment output.
SELECT
COUNT(*) AS Silver_Payment_Rows,
COUNT(DISTINCT Claim_ID) AS Claims_With_Payments,
SUM(Paid_Amount) AS Total_Paid_Amount,
SUM(CASE WHEN Paid_Amount IS NULL THEN 1 ELSE 0 END) AS Invalid_Payment_Amounts
FROM Silver.Payments;

/* ============================================================
03_ld_build.sql
LAYER: Silver -> ld
Builds a star schema for Power BI.
Staging tables: one clean row per business ID.
Dimensions: Payer, Specialty, Provider, Member, Date.
Fact: one row per Claim_ID.
Unknown dimension key: -1.
Re-runnable: ld tables are dropped and rebuilt.
============================================================ */
USE Healthcare_Analytics;

-- Drop the fact first, then dimensions and staging tables.
DROP TABLE IF EXISTS ld.Fact_Claims;
DROP TABLE IF EXISTS ld.Dim_Date;
DROP TABLE IF EXISTS ld.Dim_Payer;
DROP TABLE IF EXISTS ld.Dim_Specialty;
DROP TABLE IF EXISTS ld.Dim_Provider;
DROP TABLE IF EXISTS ld.Dim_Member;
DROP TABLE IF EXISTS ld.Stg_Claims;
DROP TABLE IF EXISTS ld.Stg_Members;
DROP TABLE IF EXISTS ld.Stg_Providers;

/* ------------------------------------------------------------
STAGING 1: ld.Stg_Claims
Standardise claim fields and retain one row per Claim_ID.
------------------------------------------------------------ */
;WITH Trimmed AS
(
SELECT
UPPER(TRIM(Claim_ID)) AS Claim_ID,
UPPER(TRIM(Member_ID)) AS Member_ID,
UPPER(TRIM(Provider_ID)) AS Provider_ID,
UPPER(TRIM(Payer)) AS Payer,
UPPER(TRIM(Specialty)) AS Specialty,
UPPER(TRIM(Claim_Status)) AS Claim_Status,
Clean_Billed_Amount,
Clean_Service_Date
FROM Silver.Claims_Header
),
Cleaned AS
(
SELECT
CAST(CASE
WHEN Claim_ID IN ('', 'CONFLICT', 'UNKNOWN')
OR Claim_ID LIKE 'UNKNOWN[_]%'
THEN NULL ELSE Claim_ID
END AS VARCHAR(50)) AS Claim_ID,
CAST(CASE
WHEN Member_ID IN ('', 'CONFLICT', 'UNKNOWN')
OR Member_ID LIKE 'UNKNOWN[_]%'
THEN NULL ELSE Member_ID
END AS VARCHAR(50)) AS Member_ID,
CAST(CASE
WHEN Provider_ID IN ('', 'CONFLICT', 'UNKNOWN')
OR Provider_ID LIKE 'UNKNOWN[_]%'
THEN NULL ELSE Provider_ID
END AS VARCHAR(50)) AS Provider_ID,
CAST(CASE
WHEN Payer IN ('', 'CONFLICT', 'UNKNOWN')
THEN NULL ELSE Payer
END AS VARCHAR(100)) AS Payer_Name,
CAST(CASE
WHEN Specialty IN ('', 'CONFLICT', 'UNKNOWN') THEN NULL
WHEN Specialty = 'CARDIO' THEN 'CARDIOLOGY'
WHEN Specialty = 'ORTHO' THEN 'ORTHOPEDIC'
WHEN Specialty = 'PEDS' THEN 'PEDIATRICS'
WHEN Specialty = 'ONCOLGY' THEN 'ONCOLOGY'
WHEN Specialty = 'EMERGENCY MED' THEN 'EMERGENCY MEDICINE'
ELSE Specialty
END AS VARCHAR(100)) AS Specialty_Name,
CAST(CASE
WHEN Claim_Status IS NULL
OR Claim_Status IN ('', 'CONFLICT', 'UNKNOWN')
THEN 'UNKNOWN'
WHEN Claim_Status = 'PEND' THEN 'PENDING'
ELSE Claim_Status
END AS VARCHAR(20)) AS Claim_Status,
CASE
WHEN Clean_Billed_Amount = 999999.99 THEN NULL
ELSE Clean_Billed_Amount
END AS Billed_Amount,
Clean_Service_Date AS Service_Date
FROM Trimmed
),
Ranked AS
(
SELECT
*,
ROW_NUMBER() OVER
(
PARTITION BY Claim_ID
ORDER BY
(
CASE WHEN Member_ID IS NULL THEN 0 ELSE 1 END +
CASE WHEN Provider_ID IS NULL THEN 0 ELSE 1 END +
CASE WHEN Payer_Name IS NULL THEN 0 ELSE 1 END +
CASE WHEN Specialty_Name IS NULL THEN 0 ELSE 1 END +
CASE WHEN Billed_Amount IS NULL THEN 0 ELSE 1 END +
CASE WHEN Claim_Status = 'UNKNOWN' THEN 0 ELSE 1 END +
CASE WHEN Service_Date IS NULL THEN 0 ELSE 1 END
) DESC,
Service_Date DESC,
Member_ID,
Provider_ID,
Payer_Name,
Specialty_Name,
Claim_Status,
Billed_Amount
) AS Row_Num
FROM Cleaned
WHERE Claim_ID IS NOT NULL
)
SELECT
Claim_ID,
Member_ID,
Provider_ID,
Payer_Name,
Specialty_Name,
Claim_Status,
Billed_Amount,
Service_Date
INTO ld.Stg_Claims
FROM Ranked
WHERE Row_Num = 1;

/* ------------------------------------------------------------
STAGING 2: ld.Stg_Members
One clean row per Member_ID.
------------------------------------------------------------ */
;WITH Cleaned AS
(
SELECT
CAST(CASE
WHEN Member_ID IN ('', 'CONFLICT', 'UNKNOWN')
OR Member_ID LIKE 'UNKNOWN[_]%'
THEN NULL ELSE UPPER(TRIM(Member_ID))
END AS VARCHAR(50)) AS Member_ID,
CAST(CASE
WHEN Member_Name IS NULL
OR UPPER(TRIM(Member_Name)) IN ('', 'CONFLICT', 'UNKNOWN')
THEN NULL ELSE TRIM(Member_Name)
END AS VARCHAR(150)) AS Member_Name,
DOB,
CAST(CASE
WHEN State IS NULL OR UPPER(TRIM(State)) IN
('', 'CONFLICT', 'UNKNOWN', 'XX')
THEN NULL
WHEN UPPER(TRIM(State)) = 'CALIFORNIA' THEN 'CA'
WHEN UPPER(TRIM(State)) = 'NEW YORK' THEN 'NY'
ELSE UPPER(TRIM(State))
END AS VARCHAR(50)) AS State,
CAST(CASE
WHEN Payer IS NULL OR UPPER(TRIM(Payer)) IN
('', 'CONFLICT', 'UNKNOWN')
THEN NULL ELSE UPPER(TRIM(Payer))
END AS VARCHAR(100)) AS Payer_Name
FROM Silver.Members
),
Ranked AS
(
SELECT
*,
ROW_NUMBER() OVER
(
PARTITION BY Member_ID
ORDER BY
(CASE WHEN Member_Name IS NULL THEN 0 ELSE 1 END +
CASE WHEN DOB IS NULL THEN 0 ELSE 1 END +
CASE WHEN State IS NULL THEN 0 ELSE 1 END +
CASE WHEN Payer_Name IS NULL THEN 0 ELSE 1 END) DESC,
DOB DESC,
Member_Name,
State,
Payer_Name
) AS Row_Num
FROM Cleaned
WHERE Member_ID IS NOT NULL
)
SELECT
Member_ID,
Member_Name,
DOB,
State,
Payer_Name
INTO ld.Stg_Members
FROM Ranked
WHERE Row_Num = 1;

/* ------------------------------------------------------------
STAGING 3: ld.Stg_Providers
One clean row per Provider_ID.
Silver.Providers is expected to contain Specialty and NPI.
------------------------------------------------------------ */
;WITH Cleaned AS
(
SELECT
CAST(CASE
WHEN Provider_ID IS NULL
OR UPPER(TRIM(Provider_ID)) IN ('', 'CONFLICT', 'UNKNOWN')
OR UPPER(TRIM(Provider_ID)) LIKE 'UNKNOWN[_]%'
THEN NULL ELSE UPPER(TRIM(Provider_ID))
END AS VARCHAR(50)) AS Provider_ID,
CAST(CASE
WHEN Specialty IS NULL
OR UPPER(TRIM(Specialty)) IN ('', 'CONFLICT', 'UNKNOWN')
THEN NULL
WHEN UPPER(TRIM(Specialty)) = 'CARDIO' THEN 'CARDIOLOGY'
WHEN UPPER(TRIM(Specialty)) = 'ORTHO' THEN 'ORTHOPEDIC'
WHEN UPPER(TRIM(Specialty)) = 'PEDS' THEN 'PEDIATRICS'
WHEN UPPER(TRIM(Specialty)) = 'ONCOLGY' THEN 'ONCOLOGY'
WHEN UPPER(TRIM(Specialty)) = 'EMERGENCY MED' THEN 'EMERGENCY MEDICINE'
ELSE UPPER(TRIM(Specialty))
END AS VARCHAR(100)) AS Specialty_Name,
CAST(CASE
WHEN TRIM(NPI) LIKE
'[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
THEN TRIM(NPI)
ELSE NULL
END AS VARCHAR(20)) AS NPI
FROM Silver.Providers
),
Ranked AS
(
SELECT
*,
ROW_NUMBER() OVER
(
PARTITION BY Provider_ID
ORDER BY
(CASE WHEN Specialty_Name IS NULL THEN 0 ELSE 1 END +
CASE WHEN NPI IS NULL THEN 0 ELSE 1 END) DESC,
Specialty_Name,
NPI
) AS Row_Num
FROM Cleaned
WHERE Provider_ID IS NOT NULL
)
SELECT
Provider_ID,
Specialty_Name,
NPI
INTO ld.Stg_Providers
FROM Ranked
WHERE Row_Num = 1;

/* ------------------------------------------------------------
DIMENSION 1: ld.Dim_Payer
------------------------------------------------------------ */
SELECT
CAST(-1 AS INT) AS Payer_Key,
CAST('UNKNOWN' AS VARCHAR(100)) AS Payer_Name
INTO ld.Dim_Payer;
INSERT INTO ld.Dim_Payer (Payer_Key, Payer_Name)
SELECT
CAST(ROW_NUMBER() OVER (ORDER BY Payer_Name) AS INT),
Payer_Name
FROM
(
SELECT Payer_Name
FROM ld.Stg_Claims
WHERE Payer_Name IS NOT NULL
UNION
SELECT Payer_Name
FROM ld.Stg_Members
WHERE Payer_Name IS NOT NULL
) AS Payers;

/* ------------------------------------------------------------
DIMENSION 2: ld.Dim_Specialty
------------------------------------------------------------ */
SELECT
CAST(-1 AS INT) AS Specialty_Key,
CAST('UNKNOWN' AS VARCHAR(100)) AS Specialty_Name
INTO ld.Dim_Specialty;
INSERT INTO ld.Dim_Specialty (Specialty_Key, Specialty_Name)
SELECT
CAST(ROW_NUMBER() OVER (ORDER BY Specialty_Name) AS INT),
Specialty_Name
FROM
(
SELECT Specialty_Name
FROM ld.Stg_Claims
WHERE Specialty_Name IS NOT NULL
UNION
SELECT Specialty_Name
FROM ld.Stg_Providers
WHERE Specialty_Name IS NOT NULL
) AS Specialties;

/* ------------------------------------------------------------
DIMENSION 3: ld.Dim_Provider
------------------------------------------------------------ */
SELECT
CAST(-1 AS INT) AS Provider_Key,
CAST('UNKNOWN' AS VARCHAR(50)) AS Provider_ID,
CAST('UNKNOWN' AS VARCHAR(100)) AS Specialty_Name,
CAST(NULL AS VARCHAR(20)) AS NPI
INTO ld.Dim_Provider;
INSERT INTO ld.Dim_Provider
(
Provider_Key,
Provider_ID,
Specialty_Name,
NPI
)
SELECT
CAST(ROW_NUMBER() OVER (ORDER BY Provider_ID) AS INT),
Provider_ID,
ISNULL(Specialty_Name, 'UNKNOWN'),
NPI
FROM ld.Stg_Providers;

/* ------------------------------------------------------------
DIMENSION 4: ld.Dim_Member
Age is calculated as of the current date.
For a fixed historical reporting date, replace @AsOfDate.
------------------------------------------------------------ */
DECLARE @AsOfDate DATE = CAST(GETDATE() AS DATE);
SELECT
CAST(-1 AS INT) AS Member_Key,
CAST('UNKNOWN' AS VARCHAR(50)) AS Member_ID,
CAST(NULL AS VARCHAR(150)) AS Member_Name,
CAST(NULL AS DATE) AS DOB,
CAST(NULL AS INT) AS Age,
CAST('Unknown' AS VARCHAR(10)) AS Age_Band,
CAST('UNKNOWN' AS VARCHAR(50)) AS State,
CAST('UNKNOWN' AS VARCHAR(100)) AS Payer_Name
INTO ld.Dim_Member;
;WITH Aged AS
(
SELECT
*,
CASE
WHEN DOB IS NULL OR DOB > @AsOfDate THEN NULL
ELSE DATEDIFF(YEAR, DOB, @AsOfDate)
- CASE
WHEN DATEADD
(
YEAR,
DATEDIFF(YEAR, DOB, @AsOfDate),
DOB
) > @AsOfDate
THEN 1 ELSE 0
END
END AS Age
FROM ld.Stg_Members
)
INSERT INTO ld.Dim_Member
(
Member_Key,
Member_ID,
Member_Name,
DOB,
Age,
Age_Band,
State,
Payer_Name
)
SELECT
CAST(ROW_NUMBER() OVER (ORDER BY Member_ID) AS INT),
Member_ID,
Member_Name,
DOB,
Age,
CASE
WHEN Age IS NULL THEN 'Unknown'
WHEN Age < 18 THEN '0-17'
WHEN Age < 35 THEN '18-34'
WHEN Age < 50 THEN '35-49'
WHEN Age < 65 THEN '50-64'
ELSE '65+'
END,
ISNULL(State, 'UNKNOWN'),
ISNULL(Payer_Name, 'UNKNOWN')
FROM Aged;

/* ------------------------------------------------------------
DIMENSION 5: ld.Dim_Date
Date range: 2020-01-01 through 2030-12-31 (4,018 days).
------------------------------------------------------------ */
;WITH n AS
(
SELECT TOP (4018)
CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS INT) AS i
FROM sys.all_objects AS a
CROSS JOIN sys.all_objects AS b
)
SELECT
CONVERT(INT, CONVERT(CHAR(8), d, 112)) AS Date_Key,
d AS Full_Date,
YEAR(d) AS [Year],
DATEPART(QUARTER, d) AS Quarter_Num,
MONTH(d) AS Month_Num,
DATENAME(MONTH, d) AS Month_Name,
CONVERT(CHAR(7), d, 120) AS Year_Month,
DAY(d) AS Day_Of_Month,
DATENAME(WEEKDAY, d) AS Day_Name,
CASE
WHEN DATENAME(WEEKDAY, d) IN ('Saturday', 'Sunday')
THEN 1 ELSE 0
END AS Is_Weekend
INTO ld.Dim_Date
FROM
(
SELECT DATEADD(DAY, i, CAST('2020-01-01' AS DATE)) AS d
FROM n
) AS Dates;

/* ------------------------------------------------------------
FACT: ld.Fact_Claims
One row per claim.
Payments are aggregated without discarding same-amount rows.
Denial catery is the most frequent valid catery per claim.
------------------------------------------------------------ */
;WITH Pay AS
(
SELECT
Claim_ID,
SUM(Paid_Amount) AS Paid_Amount,
COUNT(Paid_Amount) AS Payment_Rows
FROM Silver.Payments
WHERE Paid_Amount IS NOT NULL
AND Paid_Amount <> 999999.99
GROUP BY Claim_ID
),
DenialCounts AS
(
SELECT
Claim_ID,
COUNT(*) AS Denial_Count
FROM Silver.Denials
GROUP BY Claim_ID
),
DenialCateryCounts AS
(
SELECT
Claim_ID,
Denial_Category,
COUNT(*) AS Catery_Count
FROM Silver.Denials
WHERE Denial_Category IS NOT NULL
AND UPPER(TRIM(Denial_Category)) NOT IN ('CONFLICT', 'UNKNOWN', '')
GROUP BY
Claim_ID,
Denial_Category
),
RankedDenialCateries AS
(
SELECT
Claim_ID,
Denial_Category,
ROW_NUMBER() OVER
(
PARTITION BY Claim_ID
ORDER BY Catery_Count DESC, Denial_Category
) AS Row_Num
FROM DenialCateryCounts
),
Den AS
(
SELECT
dc.Claim_ID,
dc.Denial_Count,
rdc.Denial_Category AS Primary_Denial_Category
FROM DenialCounts AS dc
LEFT JOIN RankedDenialCateries AS rdc
ON rdc.Claim_ID = dc.Claim_ID
AND rdc.Row_Num = 1
)
SELECT
c.Claim_ID,
ISNULL(m.Member_Key, -1) AS Member_Key,
ISNULL(pr.Provider_Key, -1) AS Provider_Key,
ISNULL(py.Payer_Key, -1) AS Payer_Key,
ISNULL(sp.Specialty_Key, -1) AS Specialty_Key,
CASE
WHEN c.Service_Date IS NULL THEN NULL
ELSE CONVERT(INT, CONVERT(CHAR(8), c.Service_Date, 112))
END AS Service_Date_Key,
c.Claim_Status,
c.Billed_Amount,
p.Paid_Amount,
ISNULL(p.Payment_Rows, 0) AS Payment_Rows,
ISNULL(d.Denial_Count, 0) AS Denial_Count,
d.Primary_Denial_Category,
CAST(CASE
WHEN c.Claim_Status = 'DENIED' THEN 1 ELSE 0
END AS INT) AS Is_Denied,
CAST(CASE
WHEN d.Claim_ID IS NOT NULL THEN 1 ELSE 0
END AS INT) AS Has_Denial_Record,
CAST(CASE
WHEN p.Claim_ID IS NOT NULL THEN 1 ELSE 0
END AS INT) AS Has_Payment,
CAST(CASE
WHEN ISNULL(p.Payment_Rows, 0) > 1 THEN 1 ELSE 0
END AS INT) AS Has_Multiple_Payments,
CAST(CASE
WHEN c.Billed_Amount < 0 THEN 1 ELSE 0
END AS INT) AS Is_Negative_Billed,
CAST(CASE
WHEN p.Paid_Amount IS NOT NULL
AND c.Billed_Amount IS NOT NULL
AND p.Paid_Amount > c.Billed_Amount
THEN 1 ELSE 0
END AS INT) AS Paid_Exceeds_Billed
INTO ld.Fact_Claims
FROM ld.Stg_Claims AS c
LEFT JOIN ld.Dim_Member AS m
ON m.Member_ID = c.Member_ID
LEFT JOIN ld.Dim_Provider AS pr
ON pr.Provider_ID = c.Provider_ID
LEFT JOIN ld.Dim_Payer AS py
ON py.Payer_Name = COALESCE(c.Payer_Name, m.Payer_Name)
LEFT JOIN ld.Dim_Specialty AS sp
ON sp.Specialty_Name = COALESCE(c.Specialty_Name, pr.Specialty_Name)
LEFT JOIN Pay AS p
ON p.Claim_ID = c.Claim_ID
LEFT JOIN Den AS d
ON d.Claim_ID = c.Claim_ID;

/* ============================================================
FINAL DATA QUALITY CHECKS
Distinct keys should equal row counts for each dimension/fact.
============================================================ */
SELECT
'Fact_Claims' AS Tbl,
COUNT(*) AS Total_Rows,
COUNT(DISTINCT Claim_ID) AS Distinct_Keys
FROM ld.Fact_Claims
UNION ALL
SELECT
'Dim_Member',
COUNT(*),
COUNT(DISTINCT Member_Key)
FROM ld.Dim_Member
UNION ALL
SELECT
'Dim_Provider',
COUNT(*),
COUNT(DISTINCT Provider_Key)
FROM ld.Dim_Provider
UNION ALL
SELECT
'Dim_Payer',
COUNT(*),
COUNT(DISTINCT Payer_Key)
FROM ld.Dim_Payer
UNION ALL
SELECT
'Dim_Specialty',
COUNT(*),
COUNT(DISTINCT Specialty_Key)
FROM ld.Dim_Specialty
UNION ALL
SELECT
'Dim_Date',
COUNT(*),
COUNT(DISTINCT Date_Key)
FROM ld.Dim_Date;

-- Check for duplicate claim keys in the fact table.
SELECT
Claim_ID,
COUNT(*) AS Duplicate_Count
FROM ld.Fact_Claims
GROUP BY Claim_ID
HAVING COUNT(*) > 1;

-- Check the number of claims mapped to UNKNOWN dimension members.
SELECT
SUM(CASE WHEN Member_Key = -1 THEN 1 ELSE 0 END) AS Unknown_Members,
SUM(CASE WHEN Provider_Key = -1 THEN 1 ELSE 0 END) AS Unknown_Providers,
SUM(CASE WHEN Payer_Key = -1 THEN 1 ELSE 0 END) AS Unknown_Payers,
SUM(CASE WHEN Specialty_Key = -1 THEN 1 ELSE 0 END) AS Unknown_Specialties
FROM ld.Fact_Claims;

-- Financial reconciliation (simple billed minus paid calculation).
SELECT
SUM(Billed_Amount) AS Total_Billed,
SUM(Paid_Amount) AS Total_Paid,
SUM(Billed_Amount) - SUM(Paid_Amount) AS Billed_Minus_Paid
FROM ld.Fact_Claims;

-- Fact-table row count versus distinct claim count.
SELECT
COUNT(*) AS Total_Claims,
COUNT(DISTINCT Claim_ID) AS Unique_Claims
FROM ld.Fact_Claims;




/* =====================================================================================================
   03_gold_build.sql                LAYER: Silver -> Gold
   WHAT IT DOES : builds the star schema Power BI reads.
                  Staging tables : Gold.Stg_Claims, Gold.Stg_Members, Gold.Stg_Providers (one clean row per ID)
                  Dimensions     : Dim_Payer, Dim_Specialty, Dim_Provider, Dim_Member, Dim_Date
                  Fact           : Gold.Fact_Claims  (ONE ROW PER CLAIM)
   KEYS         : every dimension has a -1 'UNKNOWN' row. A claim with a missing or unmatched member, provider,
                  payer or specialty points to -1, so it is kept and visible instead of being dropped.
   HOW TO RUN   : DBeaver -> open file -> Alt+X (Execute script). pipeline.py runs it automatically.
   RE-RUNNABLE  : yes (all Gold tables are dropped and rebuilt).
   ===================================================================================================== */
USE Healthcare_Analytics;
-- Drop the fact table first, then dimensions and staging tables, so the build starts clean.
DROP TABLE IF EXISTS Gold.Fact_Claims;
DROP TABLE IF EXISTS Gold.Dim_Date;
DROP TABLE IF EXISTS Gold.Dim_Payer;
DROP TABLE IF EXISTS Gold.Dim_Specialty;
DROP TABLE IF EXISTS Gold.Dim_Provider;
DROP TABLE IF EXISTS Gold.Dim_Member;
DROP TABLE IF EXISTS Gold.Stg_Claims;
DROP TABLE IF EXISTS Gold.Stg_Members;
DROP TABLE IF EXISTS Gold.Stg_Providers;
/* ---------------------------------------------------------------------------------------------------
   STAGING 1: Gold.Stg_Claims
   Final standardisation of claims: exactly ONE row per Claim_ID.
   --------------------------------------------------------------------------------------------------- */
-- CTE Trimmed: trim and upper-case the text columns; carry over the typed columns built in Silver.
WITH Trimmed AS
(
    SELECT UPPER(TRIM(Claim_ID)) AS Claim_ID, UPPER(TRIM(Member_ID)) AS Member_ID, UPPER(TRIM(Provider_ID)) AS Provider_ID,
           UPPER(TRIM(Payer)) AS Payer, UPPER(TRIM(Specialty)) AS Specialty, UPPER(TRIM(Claim_Status)) AS Claim_Status,
           Clean_Billed_Amount, Clean_Service_Date
    FROM Silver.Claims_Header
),
-- CTE Cleaned: placeholder values ('', CONFLICT, UNKNOWN, UNKNOWN_xxx) become NULL.
--   Specialty spellings are mapped to one label; PEND becomes PENDING; a missing status becomes 'UNKNOWN'.
--   The bad-value marker 999999.99 becomes NULL.
Cleaned AS
(
    SELECT
        CAST(CASE WHEN Claim_ID    IN ('','CONFLICT','UNKNOWN') OR Claim_ID    LIKE 'UNKNOWN[_]%' THEN NULL ELSE Claim_ID    END AS VARCHAR(50)) AS Claim_ID,
        CAST(CASE WHEN Member_ID   IN ('','CONFLICT','UNKNOWN') OR Member_ID   LIKE 'UNKNOWN[_]%' THEN NULL ELSE Member_ID   END AS VARCHAR(50)) AS Member_ID,
        CAST(CASE WHEN Provider_ID IN ('','CONFLICT','UNKNOWN') OR Provider_ID LIKE 'UNKNOWN[_]%' THEN NULL ELSE Provider_ID END AS VARCHAR(50)) AS Provider_ID,
        CAST(CASE WHEN Payer IN ('','CONFLICT','UNKNOWN') THEN NULL ELSE Payer END AS VARCHAR(100)) AS Payer_Name,
        CAST(CASE
                WHEN Specialty IN ('','CONFLICT','UNKNOWN') THEN NULL
                WHEN Specialty = 'CARDIO'        THEN 'CARDIOLOGY'
                WHEN Specialty = 'ORTHO'         THEN 'ORTHOPEDIC'
                WHEN Specialty = 'PEDS'          THEN 'PEDIATRICS'
                WHEN Specialty = 'ONCOLGY'       THEN 'ONCOLOGY'
                WHEN Specialty = 'EMERGENCY MED' THEN 'EMERGENCY MEDICINE'
                ELSE Specialty
             END AS VARCHAR(100)) AS Specialty_Name,
        CAST(CASE
                WHEN Claim_Status IS NULL OR Claim_Status IN ('','CONFLICT','UNKNOWN') THEN 'UNKNOWN'
                WHEN Claim_Status = 'PEND' THEN 'PENDING'
                ELSE Claim_Status
             END AS VARCHAR(20)) AS Claim_Status,
        CASE WHEN Clean_Billed_Amount = 999999.99 THEN NULL ELSE Clean_Billed_Amount END AS Billed_Amount,
        Clean_Service_Date AS Service_Date
    FROM Trimmed
),
-- CTE Ranked: when one Claim_ID appears in several versions, rank them by completeness (most filled columns
--   first, then latest service date). Row_Num = 1 is the best version.
Ranked AS
(
    SELECT *,
        ROW_NUMBER() OVER
        (
            PARTITION BY Claim_ID
            ORDER BY (CASE WHEN Member_ID      IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Provider_ID    IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Payer_Name     IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Specialty_Name IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Billed_Amount  IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Claim_Status = 'UNKNOWN' THEN 0 ELSE 1 END +
                      CASE WHEN Service_Date   IS NULL THEN 0 ELSE 1 END) DESC,
                     Service_Date DESC
        ) AS Row_Num
    FROM Cleaned
    WHERE Claim_ID IS NOT NULL
)
SELECT Claim_ID, Member_ID, Provider_ID, Payer_Name, Specialty_Name, Claim_Status, Billed_Amount, Service_Date
-- Keep only the best version of each claim and save it as Gold.Stg_Claims.
INTO Gold.Stg_Claims
FROM Ranked
WHERE Row_Num = 1;
/* ---------------------------------------------------------------------------------------------------
   STAGING 2: Gold.Stg_Members
   One clean row per Member_ID. Placeholders -> NULL; State 'CALIFORNIA' -> CA, 'NEW YORK' -> NY, 'XX' -> NULL.
   The most complete row wins when a Member_ID has several versions.
   --------------------------------------------------------------------------------------------------- */
WITH Cleaned AS
(
    SELECT
        CAST(CASE WHEN Member_ID IN ('','CONFLICT','UNKNOWN') OR Member_ID LIKE 'UNKNOWN[_]%' THEN NULL ELSE Member_ID END AS VARCHAR(50)) AS Member_ID,
        CAST(CASE WHEN Member_Name IS NULL OR UPPER(Member_Name) IN ('','CONFLICT','UNKNOWN') THEN NULL ELSE Member_Name END AS VARCHAR(150)) AS Member_Name,
        DOB,
        CAST(CASE
                WHEN State IS NULL OR State IN ('','CONFLICT','UNKNOWN','XX') THEN NULL
                WHEN State = 'CALIFORNIA' THEN 'CA'
                WHEN State = 'NEW YORK'   THEN 'NY'
                ELSE State
             END AS VARCHAR(50)) AS State,
        CAST(CASE WHEN Payer IS NULL OR Payer IN ('','CONFLICT','UNKNOWN') THEN NULL ELSE Payer END AS VARCHAR(100)) AS Payer_Name
    FROM Silver.Members
),
Ranked AS
(
    SELECT *,
        ROW_NUMBER() OVER
        (
            PARTITION BY Member_ID
            ORDER BY (CASE WHEN Member_Name IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN DOB         IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN State       IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN Payer_Name  IS NULL THEN 0 ELSE 1 END) DESC
        ) AS Row_Num
    FROM Cleaned
    WHERE Member_ID IS NOT NULL
)
SELECT Member_ID, Member_Name, DOB, State, Payer_Name
INTO Gold.Stg_Members
FROM Ranked
WHERE Row_Num = 1;
/* ---------------------------------------------------------------------------------------------------
   STAGING 3: Gold.Stg_Providers
   One clean row per Provider_ID. Placeholders -> NULL. An NPI is valid only if it is exactly 10 digits, else NULL.
   --------------------------------------------------------------------------------------------------- */
WITH Cleaned AS
(
    SELECT
        CAST(CASE WHEN Provider_ID IN ('','CONFLICT','UNKNOWN') OR Provider_ID LIKE 'UNKNOWN[_]%' THEN NULL ELSE Provider_ID END AS VARCHAR(50)) AS Provider_ID,
        CAST(CASE WHEN Specialty IS NULL OR Specialty IN ('','CONFLICT','UNKNOWN') THEN NULL ELSE Specialty END AS VARCHAR(100)) AS Specialty_Name,
        CAST(CASE WHEN NPI LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' THEN NPI END AS VARCHAR(20)) AS NPI
    FROM Silver.Providers
),
Ranked AS
(
    SELECT *,
        ROW_NUMBER() OVER
        (
            PARTITION BY Provider_ID
            ORDER BY (CASE WHEN Specialty_Name IS NULL THEN 0 ELSE 1 END +
                      CASE WHEN NPI            IS NULL THEN 0 ELSE 1 END) DESC
        ) AS Row_Num
    FROM Cleaned
    WHERE Provider_ID IS NOT NULL
)
SELECT Provider_ID, Specialty_Name, NPI
INTO Gold.Stg_Providers
FROM Ranked
WHERE Row_Num = 1;
/* ---------------------------------------------------------------------------------------------------
   DIMENSIONS
   Each one is created with its -1 'UNKNOWN' row first, then the real rows are added.
   --------------------------------------------------------------------------------------------------- */
-- Dim_Payer: create the table containing only the UNKNOWN row (Payer_Key = -1).
SELECT CAST(-1 AS INT) AS Payer_Key, CAST('UNKNOWN' AS VARCHAR(100)) AS Payer_Name
INTO Gold.Dim_Payer;
-- Add every distinct payer found in claims or members; ROW_NUMBER makes the surrogate key 1, 2, 3...
INSERT INTO Gold.Dim_Payer (Payer_Key, Payer_Name)
SELECT CAST(ROW_NUMBER() OVER (ORDER BY Payer_Name) AS INT), Payer_Name
FROM (SELECT Payer_Name FROM Gold.Stg_Claims  WHERE Payer_Name IS NOT NULL
      UNION
      SELECT Payer_Name FROM Gold.Stg_Members WHERE Payer_Name IS NOT NULL) p;
-- Dim_Specialty: UNKNOWN row (-1).
SELECT CAST(-1 AS INT) AS Specialty_Key, CAST('UNKNOWN' AS VARCHAR(100)) AS Specialty_Name
INTO Gold.Dim_Specialty;
-- Add every distinct specialty from claims or providers.
INSERT INTO Gold.Dim_Specialty (Specialty_Key, Specialty_Name)
SELECT CAST(ROW_NUMBER() OVER (ORDER BY Specialty_Name) AS INT), Specialty_Name
FROM (SELECT Specialty_Name FROM Gold.Stg_Claims    WHERE Specialty_Name IS NOT NULL
      UNION
      SELECT Specialty_Name FROM Gold.Stg_Providers WHERE Specialty_Name IS NOT NULL) s;
-- Dim_Provider: UNKNOWN row (-1).
SELECT CAST(-1 AS INT) AS Provider_Key, CAST('UNKNOWN' AS VARCHAR(50)) AS Provider_ID,
       CAST('UNKNOWN' AS VARCHAR(100)) AS Specialty_Name, CAST(NULL AS VARCHAR(20)) AS NPI
INTO Gold.Dim_Provider;
-- Add one row per provider from Gold.Stg_Providers; a missing specialty becomes 'UNKNOWN'.
INSERT INTO Gold.Dim_Provider (Provider_Key, Provider_ID, Specialty_Name, NPI)
SELECT CAST(ROW_NUMBER() OVER (ORDER BY Provider_ID) AS INT), Provider_ID, ISNULL(Specialty_Name, 'UNKNOWN'), NPI
FROM Gold.Stg_Providers;
-- Dim_Member: UNKNOWN row (-1).
SELECT CAST(-1 AS INT) AS Member_Key, CAST('UNKNOWN' AS VARCHAR(50)) AS Member_ID, CAST(NULL AS VARCHAR(150)) AS Member_Name,
       CAST(NULL AS DATE) AS DOB, CAST(NULL AS INT) AS Age, CAST('Unknown' AS VARCHAR(10)) AS Age_Band,
       CAST('UNKNOWN' AS VARCHAR(50)) AS State, CAST('UNKNOWN' AS VARCHAR(100)) AS Payer_Name
INTO Gold.Dim_Member;
-- Aged: calculate each member's age at 2024-12-31 (a missing or future DOB gives NULL).
WITH Aged AS
(
    SELECT *,
        -- age measured at 2024-12-31 (change this date if your data moves to another year)
        CASE WHEN DOB IS NULL OR DOB > '2024-12-31' THEN NULL
             ELSE DATEDIFF(YEAR, DOB, '2024-12-31')
                  - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, DOB, '2024-12-31'), DOB) > '2024-12-31' THEN 1 ELSE 0 END
        END AS Age
    FROM Gold.Stg_Members
)
-- Add one row per member with an age band (0-17, 18-34, 35-49, 50-64, 65+, Unknown); missing State/Payer become 'UNKNOWN'.
INSERT INTO Gold.Dim_Member (Member_Key, Member_ID, Member_Name, DOB, Age, Age_Band, State, Payer_Name)
SELECT CAST(ROW_NUMBER() OVER (ORDER BY Member_ID) AS INT), Member_ID, Member_Name, DOB, Age,
       CASE WHEN Age IS NULL THEN 'Unknown' WHEN Age < 18 THEN '0-17' WHEN Age < 35 THEN '18-34'
            WHEN Age < 50 THEN '35-49' WHEN Age < 65 THEN '50-64' ELSE '65+' END,
       ISNULL(State, 'UNKNOWN'), ISNULL(Payer_Name, 'UNKNOWN')
FROM Aged;
-- Dim_Date: a calendar table. n = numbers 0..4017, turned into every date from 2020-01-01 to 2030-12-31.
--   Date_Key is the integer yyyymmdd (for example 20240315); Power BI relates it to Fact_Claims.Service_Date_Key.
WITH n AS
(
    SELECT TOP (4018) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS INT) AS i      -- 2020-01-01 .. 2030-12-31
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
SELECT CONVERT(INT, FORMAT(d, 'yyyyMMdd')) AS Date_Key,
       d                                   AS Full_Date,
       YEAR(d)                             AS [Year],
       DATEPART(QUARTER, d)                AS Quarter_Num,
       MONTH(d)                            AS Month_Num,
       DATENAME(MONTH, d)                  AS Month_Name,
       FORMAT(d, 'yyyy-MM')                AS Year_Month,
       DAY(d)                              AS Day_Of_Month,
       DATENAME(WEEKDAY, d)                AS Day_Name,
       CASE WHEN DATENAME(WEEKDAY, d) IN ('Saturday','Sunday') THEN 1 ELSE 0 END AS Is_Weekend
INTO Gold.Dim_Date
FROM (SELECT DATEADD(DAY, i, CAST('2020-01-01' AS DATE)) AS d FROM n) x;
/* ---------------------------------------------------------------------------------------------------
   FACT: Gold.Fact_Claims  (ONE ROW PER CLAIM)
   Pay : total paid and number of payment rows per claim (the 999999.99 marker and blanks are ignored).
   Den : number of denial records and one denial category per claim ('CONFLICT'/'UNKNOWN' categories ignored).
   --------------------------------------------------------------------------------------------------- */
WITH Pay AS
(
    SELECT Claim_ID, SUM(Paid_Amount) AS Paid_Amount, COUNT(Paid_Amount) AS Payment_Rows
    FROM Silver.Payments
    WHERE Paid_Amount IS NOT NULL AND Paid_Amount <> 999999.99
    GROUP BY Claim_ID
),
Den AS
(
    SELECT Claim_ID, COUNT(*) AS Denial_Count,
           MIN(CASE WHEN Denial_Category IN ('CONFLICT','UNKNOWN') THEN NULL ELSE Denial_Category END) AS Primary_Denial_Category
    FROM Silver.Denials
    GROUP BY Claim_ID
)
-- ISNULL(..., -1): a claim with no matching member/provider/payer/specialty points to the UNKNOWN row.
-- Service_Date_Key stays NULL when the date is missing, so Power BI shows it as (Blank).
-- Flag columns (1/0): Is_Denied (status = DENIED), Has_Denial_Record (row exists in the denials file),
--   Has_Payment, Has_Multiple_Payments, Is_Negative_Billed, Paid_Exceeds_Billed. Use them in your KPIs.
SELECT
    c.Claim_ID,
    ISNULL(m.Member_Key, -1)     AS Member_Key,
    ISNULL(pr.Provider_Key, -1)  AS Provider_Key,
    ISNULL(py.Payer_Key, -1)     AS Payer_Key,
    ISNULL(sp.Specialty_Key, -1) AS Specialty_Key,
    CASE WHEN c.Service_Date IS NULL THEN NULL ELSE CONVERT(INT, FORMAT(c.Service_Date, 'yyyyMMdd')) END AS Service_Date_Key,
    c.Claim_Status,
    c.Billed_Amount,
    p.Paid_Amount,
    ISNULL(p.Payment_Rows, 0)    AS Payment_Rows,
    ISNULL(d.Denial_Count, 0)    AS Denial_Count,
    d.Primary_Denial_Category,
    CAST(CASE WHEN c.Claim_Status = 'DENIED' THEN 1 ELSE 0 END AS INT)                  AS Is_Denied,
    CAST(CASE WHEN d.Claim_ID IS NOT NULL THEN 1 ELSE 0 END AS INT)                     AS Has_Denial_Record,
    CAST(CASE WHEN p.Claim_ID IS NOT NULL THEN 1 ELSE 0 END AS INT)                     AS Has_Payment,
    CAST(CASE WHEN ISNULL(p.Payment_Rows, 0) > 1 THEN 1 ELSE 0 END AS INT)              AS Has_Multiple_Payments,
    CAST(CASE WHEN c.Billed_Amount < 0 THEN 1 ELSE 0 END AS INT)                        AS Is_Negative_Billed,
    CAST(CASE WHEN p.Paid_Amount > c.Billed_Amount THEN 1 ELSE 0 END AS INT)            AS Paid_Exceeds_Billed
INTO Gold.Fact_Claims
FROM Gold.Stg_Claims c
-- LEFT JOINs keep every claim even when no match is found. Payer and Specialty fall back to the member's payer / provider's specialty.
LEFT JOIN Gold.Dim_Member    m  ON m.Member_ID       = c.Member_ID
LEFT JOIN Gold.Dim_Provider  pr ON pr.Provider_ID    = c.Provider_ID
LEFT JOIN Gold.Dim_Payer     py ON py.Payer_Name     = COALESCE(c.Payer_Name, m.Payer_Name)
LEFT JOIN Gold.Dim_Specialty sp ON sp.Specialty_Name = COALESCE(c.Specialty_Name, pr.Specialty_Name)
LEFT JOIN Pay                p  ON p.Claim_ID        = c.Claim_ID
LEFT JOIN Den                d  ON d.Claim_ID        = c.Claim_ID;
/* ---------------------------------------------------------------------------------------------------
   CHECKS
   On every line Distinct_Keys must equal Total_Rows (no duplicate keys).
   Expected: Fact_Claims 99,611 | Dim_Member 19,896 | Dim_Provider 4,963 | Dim_Date 4,018
   --------------------------------------------------------------------------------------------------- */
SELECT 'Fact_Claims'  AS Tbl, COUNT(*) AS Total_Rows, COUNT(DISTINCT Claim_ID)     AS Distinct_Keys FROM Gold.Fact_Claims
UNION ALL SELECT 'Dim_Member',    COUNT(*), COUNT(DISTINCT Member_Key)    FROM Gold.Dim_Member
UNION ALL SELECT 'Dim_Provider',  COUNT(*), COUNT(DISTINCT Provider_Key)  FROM Gold.Dim_Provider
UNION ALL SELECT 'Dim_Payer',     COUNT(*), COUNT(DISTINCT Payer_Key)     FROM Gold.Dim_Payer
UNION ALL SELECT 'Dim_Specialty', COUNT(*), COUNT(DISTINCT Specialty_Key) FROM Gold.Dim_Specialty
UNION ALL SELECT 'Dim_Date',      COUNT(*), COUNT(DISTINCT Date_Key)      FROM Gold.Dim_Date;
