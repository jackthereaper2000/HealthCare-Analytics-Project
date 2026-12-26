-- Check the SQL Server instance name, current database,
-- and currently connected user.
SELECT
 @@SERVERNAME AS Server_Name,
 DB_NAME() AS Current_Database,
 SYSTEM_USER AS Connected_User;
-- Create the database for the Healthcare Analytics project.
CREATE DATABASE Healthcare_Analytics;
-- Switch the current database context.
USE Healthcare_Analytics;
-- Verify that the new database is active.
SELECT DB_NAME() AS Current_Database;
-- Bronze stores raw data imported from source files.
CREATE SCHEMA Bronze;
-- Silver stores cleaned and standardized data.
CREATE SCHEMA Silver;
-- Gold stores business-ready facts, dimensions and aggregates.
CREATE SCHEMA Gold;
-- Verify that all three schemas exist.
SELECT name
FROM sys.schemas
WHERE name IN ('Bronze', 'Silver', 'Gold');


-- Count the records currently loaded into the raw Claims table.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Claims_Header;


-- Store the source amount as text in Bronze.
-- This accommodates values such as '$1,500' and '(250.00)'.
-- Convert the values to DECIMAL later in the Silver layer.
ALTER TABLE Bronze.Bronze_Claims_Header
ALTER COLUMN Billed_Amount NVARCHAR(255);




-- Import the raw Claims Header CSV into the Bronze table.
-- FIRSTROW = 2 skips the header row.
-- FORMAT = 'CSV' identifies the file format.
-- FIELDQUOTE handles values enclosed in double quotes.
-- FIELDTERMINATOR identifies comma-separated columns.
-- CODEPAGE = '65001' supports UTF-8 text.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Claims_Header
FROM 'C:\SQLData\Bronze_Claims_Header.csv'
WITH (
 FORMAT = 'CSV',
 FIRSTROW = 2,
 FIELDQUOTE = '"',
 FIELDTERMINATOR = ',',
 CODEPAGE = '65001'
);




-- Store raw denial identifiers, claim identifiers and categories.
CREATE TABLE Bronze.Bronze_Denials
(
 Denial_ID NVARCHAR(255),
 Claim_ID NVARCHAR(255),
 Denial_Category NVARCHAR(255)
);
-- Store raw member details.
CREATE TABLE Bronze.Bronze_Members
(
 Member_ID NVARCHAR(255),
 Member_Name NVARCHAR(255),
 DOB NVARCHAR(255),
 State NVARCHAR(255),
 Payer NVARCHAR(255)
);
-- Store raw claim payment information.
CREATE TABLE Bronze.Bronze_Payments
(
 Claim_ID NVARCHAR(255),
 Paid_Amount NVARCHAR(255)
);
-- Store raw provider identifiers and specialties.
CREATE TABLE Bronze.Bronze_Providers
(
 Provider_ID NVARCHAR(255),
 Speciality NVARCHAR(255),
 NPI NVARCHAR(255)
);


-- Import raw Denials data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Denials
FROM 'C:\SQLData\Messy_Denials.csv'
WITH (
 FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
 FIELDTERMINATOR = ',', CODEPAGE = '65001'
);
-- Import raw Members data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Members
FROM 'C:\SQLData\Messy_Members.csv'
WITH (
 FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
 FIELDTERMINATOR = ',', CODEPAGE = '65001'
);
-- Import raw Payments data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Payments
FROM 'C:\SQLData\Messy_Payments.csv'
WITH (
 FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
 FIELDTERMINATOR = ',', CODEPAGE = '65001'
);
-- Import raw Providers data.
BULK INSERT Healthcare_Analytics.Bronze.Bronze_Providers
FROM 'C:\SQLData\Messy_Providers.csv'
WITH (
 FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"',
 FIELDTERMINATOR = ',', CODEPAGE = '65001'
);




-- Count raw member records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Members;
-- Count raw payment records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Payments;
-- Count raw denial records.
SELECT COUNT(*) AS Total_Records
FROM Bronze.Bronze_Denials;
-- Display row counts for all five Bronze tables in one result.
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



-- Normalize Claim_ID by trimming spaces and converting to uppercase.
-- Duplicate_Claim_ID_Groups counts IDs appearing more than once.
-- Extra_Rows counts the additional rows beyond the first occurrence.
SELECT
 COUNT(*) AS Duplicate_Claim_ID_Groups,
 SUM(Occurrences - 1) AS Extra_Rows
FROM (
 SELECT
 UPPER(TRIM(Claim_ID)) AS Clean_Claim_ID,
 COUNT(*) AS Occurrences
 FROM Bronze.Bronze_Claims_Header
 WHERE Claim_ID IS NOT NULL
 AND TRIM(Claim_ID) <> ''
 GROUP BY UPPER(TRIM(Claim_ID))
 HAVING COUNT(*) > 1
) AS Duplicates;


-- Group by all selected claim attributes to find identical rows.
-- HAVING COUNT(*) > 1 returns only groups with duplicates.
SELECT
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date,
 COUNT(*) AS Duplicate_Count
FROM Bronze.Bronze_Claims_Header
GROUP BY
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date
HAVING COUNT(*) > 1
ORDER BY Duplicate_Count DESC;



-- Preview the first 100 rows after basic text cleaning.
-- UPPER standardizes text casing; TRIM removes outer spaces.
-- Amount and date values are trimmed but not converted here.
SELECT TOP 100
 UPPER(TRIM(Claim_ID)) AS Claim_ID,
 UPPER(TRIM(Member_ID)) AS Member_ID,
 UPPER(TRIM(Provider_ID)) AS Provider_ID,
 UPPER(TRIM(Payer)) AS Payer,
 UPPER(TRIM(Specialty)) AS Specialty,
 TRIM(Billed_Amount) AS Billed_Amount,
 UPPER(TRIM(Claim_Status)) AS Claim_Status,
 TRIM(Service_Date) AS Service_Date
FROM Bronze.Bronze_Claims_Header;




-- Remove currency symbols and thousands separators.
-- Convert accounting-style negatives such as (250.00) to -250.00.
-- TRY_CONVERT returns NULL for values that cannot be converted.
-- This query previews cleaned amounts; it does not update Bronze.
WITH Cleaned_Amounts AS
(
 SELECT
 Claim_ID,
 Billed_Amount,
 TRY_CONVERT(
 DECIMAL(18,2),
 CASE
 WHEN TRIM(Billed_Amount) LIKE '(%)'
 THEN '-' + REPLACE(
 REPLACE(
 REPLACE(
 REPLACE(TRIM(Billed_Amount), '(', ''),
 ')', ''
 ),
 ',', ''
 ),
 '$', ''
 )
 ELSE REPLACE(
 REPLACE(TRIM(Billed_Amount), '$', ''),
 ',', ''
 )
 END
 ) AS Clean_Billed_Amount
 FROM Bronze.Bronze_Claims_Header
)
SELECT TOP 100 *
FROM Cleaned_Amounts;



-- Inspect column names, data types, lengths and nullability.
-- Use the actual table name: Bronze_Claims_Header.
SELECT
 COLUMN_NAME,
 DATA_TYPE,
 CHARACTER_MAXIMUM_LENGTH,
 IS_NULLABLE
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Bronze'
 AND TABLE_NAME = 'Bronze_Claims_Header'
ORDER BY ORDINAL_POSITION;




-- Group identical rows and count their occurrences.
-- Unique_Row_Patterns counts distinct row combinations.
-- Exact_Duplicate_Rows counts extra copies beyond the first.
WITH Duplicate_Check AS
(
 SELECT
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date,
 COUNT(*) AS Occurrences
 FROM Bronze.Bronze_Claims_Header
 GROUP BY
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date
)
SELECT
 COUNT(*) AS Unique_Row_Patterns,
 SUM(Occurrences - 1) AS Exact_Duplicate_Rows
FROM Duplicate_Check;



-- ROW_NUMBER numbers rows within each identical-record group.
-- PARTITION BY defines which columns must match to be duplicates.
-- Row_Num = 1 retains one copy of each exact row pattern.
-- SELECT INTO creates Silver.Claims_Header from the cleaned result.
-- Bronze is preserved as the raw source layer.
WITH Deduplicated_Claims AS (
 SELECT
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date,
 ROW_NUMBER() OVER
 (
 PARTITION BY
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date
 ORDER BY Claim_ID
 ) AS Row_Num
 FROM Bronze.Bronze_Claims_Header )
SELECT
 Claim_ID,
 Member_ID,
 Provider_ID,
 Payer,
 Specialty,
 Billed_Amount,
 Claim_Status,
 Service_Date
INTO Silver.Claims_Header
FROM Deduplicated_Claims
WHERE Row_Num = 1;


-- Count total records and distinct denial IDs.
-- Count missing denial IDs, claim IDs and denial categories.
SELECT
 COUNT(*) AS Total_Records,
 COUNT(DISTINCT Denial_ID) AS Unique_Denial_IDs,
 SUM(CASE
 WHEN Denial_ID IS NULL OR TRIM(Denial_ID) = ''
 THEN 1 ELSE 0 END) AS Missing_Denial_IDs,
 SUM(CASE
 WHEN Claim_ID IS NULL OR TRIM(Claim_ID) = ''
 THEN 1 ELSE 0 END) AS Missing_Claim_IDs,
 SUM(CASE
 WHEN Denial_Category IS NULL OR TRIM(Denial_Category) = ''
 THEN 1 ELSE 0 END) AS Missing_Denial_Categories
FROM Bronze.Bronze_Denials;



-- Identify identical Denial_ID, Claim_ID and Denial_Category rows.
WITH Duplicate_Denials AS (
 SELECT
 Denial_ID,
 Claim_ID,
 Denial_Category,
 COUNT(*) AS Occurrences
 FROM Bronze.Bronze_Denials
 GROUP BY Denial_ID, Claim_ID, Denial_Category )
SELECT
 COUNT(*) AS Unique_Row_Patterns,
 SUM(Occurrences - 1) AS Exact_Duplicate_Rows
FROM Duplicate_Denials;




-- Standardize IDs and categories using TRIM and UPPER.
-- NULLIF changes empty strings into NULL.
-- ROW_NUMBER identifies duplicate cleaned combinations.
-- Keep one copy and exclude rows missing Denial_ID or Claim_ID.
-- Store the result in Silver.Denials.
WITH Cleaned_Denials AS
(
 SELECT
 CAST(NULLIF(UPPER(TRIM(Denial_ID)), '') AS VARCHAR(50))
 AS Denial_ID,
 CAST(NULLIF(UPPER(TRIM(Claim_ID)), '') AS VARCHAR(50))
 AS Claim_ID,
 CAST(NULLIF(UPPER(TRIM(Denial_Category)), '') AS VARCHAR(100))
 AS Denial_Category
 FROM Bronze.Bronze_Denials
),
Deduplicated_Denials AS
(
 SELECT
 *,
 ROW_NUMBER() OVER
 (
 PARTITION BY Denial_ID, Claim_ID, Denial_Category
 ORDER BY Denial_ID
 ) AS Row_Num
 FROM Cleaned_Denials
)
SELECT
 Denial_ID,
 Claim_ID,
 Denial_Category
INTO Silver.Denials
FROM Deduplicated_Denials
WHERE Row_Num = 1
 AND Denial_ID IS NOT NULL
 AND Claim_ID IS NOT NULL;




-- Preview Fact_claims. This table must already exist.
SELECT *
FROM Fact_claims;
-- Count the cleaned denial records.
SELECT COUNT(*) AS Silver_Denials
FROM Silver.Denials;
-- Inspect the Silver Denials columns and data types.
SELECT
 COLUMN_NAME,
 DATA_TYPE,
 CHARACTER_MAXIMUM_LENGTH
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Silver'
 AND TABLE_NAME = 'Denials'
 
 
 
 -- Standardize Member_ID, State and Payer to uppercase.
-- Trim Member_Name and convert blank values to NULL.
-- COALESCE tries several common date formats for DOB:
-- 23 = yyyy-mm-dd; 101 = mm/dd/yyyy;
-- 105 = dd-mm-yyyy; 111 = yyyy/mm/dd.
-- Invalid DOB values become NULL.
-- ROW_NUMBER removes exact duplicate cleaned member rows.
-- Rows without Member_ID are excluded.
-- Store the result in Silver.Members.
WITH Cleaned_Members AS
(
 SELECT
 CAST(NULLIF(UPPER(TRIM(Member_ID)), '') AS VARCHAR(50))
 AS Member_ID,
 CAST(NULLIF(TRIM(Member_Name), '') AS VARCHAR(150))
 AS Member_Name,
 COALESCE(
 TRY_CONVERT(DATE, TRIM(DOB), 23),
 TRY_CONVERT(DATE, TRIM(DOB), 101),
 TRY_CONVERT(DATE, TRIM(DOB), 105),
 TRY_CONVERT(DATE, TRIM(DOB), 111)
 ) AS DOB,
 CAST(NULLIF(UPPER(TRIM(State)), '') AS VARCHAR(50))
 AS State,
 CAST(NULLIF(UPPER(TRIM(Payer)), '') AS VARCHAR(100))
 AS Payer
 FROM Bronze.Bronze_Members
),
Deduplicated_Members AS
(
 SELECT
 *,
 ROW_NUMBER() OVER
 (
 PARTITION BY Member_ID, Member_Name, DOB, State, Payer
 ORDER BY Member_ID
 ) AS Row_Num
 FROM Cleaned_Members
)
SELECT
 Member_ID,
 Member_Name,
 DOB,
 State,
 Payer
INTO Silver.Members
FROM Deduplicated_Members
WHERE Row_Num = 1
 AND Member_ID IS NOT NULL;
 
 
 
 
 
 -- Standardize Claim_ID by trimming spaces and converting to uppercase.
-- Remove dollar signs and commas from Paid_Amount.
-- Convert accounting negatives such as (500.00) to -500.00.
-- TRY_CONVERT changes valid amounts to DECIMAL(18,2);
-- invalid values become NULL.
-- ROW_NUMBER removes repeated Claim_ID + Paid_Amount combinations.
-- Exclude records without Claim_ID and create Silver.Payments.
WITH Cleaned_Payments AS
(
 SELECT
 CAST(NULLIF(UPPER(TRIM(Claim_ID)), '') AS VARCHAR(50))
 AS Claim_ID,
 TRY_CONVERT(
 DECIMAL(18,2),
 CASE
 WHEN TRIM(Paid_Amount) LIKE '(%)'
 THEN '-' + REPLACE(
 REPLACE(
 REPLACE(
 REPLACE(TRIM(Paid_Amount), '(', ''),
 ')', ''
 ),
 ',', ''
 ),
 '$', ''
 )
 ELSE REPLACE(
 REPLACE(TRIM(Paid_Amount), '$', ''),
 ',', ''
 )
 END
 ) AS Paid_Amount
 FROM Bronze.Bronze_Payments
),
Deduplicated_Payments AS
(
 SELECT
 *,
 ROW_NUMBER() OVER
 (
 PARTITION BY Claim_ID, Paid_Amount
 ORDER BY Claim_ID
 ) AS Row_Num
 FROM Cleaned_Payments
)
SELECT
 Claim_ID,
 Paid_Amount
INTO Silver.Payments
FROM Deduplicated_Payments
WHERE Row_Num = 1
 AND Claim_ID IS NOT NULL;
 
 
 
 
 -- Retrieve the column names, data types and order
-- from the raw Bronze Providers table.
SELECT
 COLUMN_NAME,
 DATA_TYPE
FROM Healthcare_Analytics.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Bronze'
 AND TABLE_NAME = 'Bronze_Providers'
ORDER BY ORDINAL_POSITION;



-- Preview the first 10 provider records before transformation.
-- Use this to inspect specialty spellings and NPI values.
SELECT TOP 10
 Provider_ID,
 Speciality,
 NPI
FROM Bronze.Bronze_Providers;



-- Standardize Provider_ID and remove blank identifiers.
-- Map common specialty variations to consistent labels:
-- CARDIO -> CARDIOLOGY; ORTHO -> ORTHOPEDIC;
-- PEDS -> PEDIATRICS; ONCOLGY -> ONCOLOGY;
-- EMERGENCY MED -> EMERGENCY MEDICINE.
-- Keep NPI as text to preserve identifier formatting.
-- DISTINCT removes identical output rows.
-- Store the cleaned result in Silver.Providers.
SELECT DISTINCT
 CAST(NULLIF(UPPER(TRIM(Provider_ID)), '') AS VARCHAR(50))
 AS Provider_ID,
 CAST(
 CASE
 WHEN UPPER(TRIM(Speciality)) IN ('CARDIO', 'CARDIOLOGY')
 THEN 'CARDIOLOGY'
 WHEN UPPER(TRIM(Speciality)) IN ('ORTHO', 'ORTHOPEDIC')
 THEN 'ORTHOPEDIC'
 WHEN UPPER(TRIM(Speciality)) IN ('PEDS', 'PEDIATRICS')
 THEN 'PEDIATRICS'
 WHEN UPPER(TRIM(Speciality)) IN ('ONCOLGY', 'ONCOLOGY')
 THEN 'ONCOLOGY'
 WHEN UPPER(TRIM(Speciality)) IN
 ('EMERGENCY MED', 'EMERGENCY MEDICINE')
 THEN 'EMERGENCY MEDICINE'
 ELSE NULLIF(UPPER(TRIM(Speciality)), '')
 END AS VARCHAR(100)
 ) AS Specialty,
 CAST(NULLIF(TRIM(NPI), '') AS VARCHAR(20)) AS NPI
INTO Silver.Providers
FROM Bronze.Bronze_Providers
WHERE NULLIF(TRIM(Provider_ID), '') IS NOT NULL;

--added Overpayment records column rest is correct payment
ALTER TABLE Silver.Payments
ADD
    Potential_Duplicate_Payment BIT NULL,
    Potential_Overpayment BIT NULL;

-----Rather than changing your existing Silver table immediately, 
--recommended preserving all payment occurrences in a review table.

SELECT
    NULLIF(UPPER(TRIM(Claim_ID)), '') AS Claim_ID,
    TRY_CONVERT(
        DECIMAL(18,2),
        REPLACE(
            REPLACE(
                REPLACE(
                    REPLACE(TRIM(Paid_Amount), '$', ''),
                    ',', ''
                ),
                '(', '-'
            ),
            ')', ''
        )
    ) AS Paid_Amount,
    ROW_NUMBER() OVER
    (
        PARTITION BY
            UPPER(TRIM(Claim_ID)),
            TRIM(Paid_Amount)
        ORDER BY (SELECT NULL)
    ) AS Payment_Occurrence
INTO Silver.Payments_Review
FROM Bronze.Bronze_Payments;

----This identifies repeated payment values within each claim.
SELECT
    Claim_ID,
    Paid_Amount,
    Payment_Occurrence,
    CASE
        WHEN Payment_Occurrence > 1 THEN 1
        ELSE 0
    END AS Potential_Duplicate_Payment
FROM Silver.Payments_Review;


SELECT
    Claim_ID,
    SUM(Paid_Amount) AS Total_Paid
FROM Silver.Payments_Review
GROUP BY Claim_ID;

---select top 20 for testing
SELECT TOP 20
    Claim_ID,
    Paid_Amount
FROM Bronze.Bronze_Payments;

---Count missing Claim IDs in Bronze
SELECT
    COUNT(*) AS Total_Records,
    COUNT(Claim_ID) AS Non_Null_Claim_IDs,
    COUNT(*) - COUNT(Claim_ID) AS Null_Claim_IDs
FROM Silver.Payments_Review;

---check column structiure
SELECT
    COLUMN_NAME,
    DATA_TYPE,
    CHARACTER_MAXIMUM_LENGTH
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Silver'
  AND TABLE_NAME = 'Payments_Review';


SELECT
    COUNT(*) AS Total_Records,
    COUNT(Claim_ID) AS Non_Null_Claim_IDs,
    COUNT(*) - COUNT(Claim_ID) AS Null_Claim_IDs
FROM Silver.Payments_Review;


----Add a missing Claim ID flag
ALTER TABLE Silver.Payments_Review
ADD Missing_Claim_ID BIT NULL;


UPDATE Silver.Payments_Review
SET Missing_Claim_ID =
    CASE
        WHEN Claim_ID IS NULL
          OR TRIM(Claim_ID) = ''
        THEN 1
        ELSE 0
    END;
SELECT
    Missing_Claim_ID,
    COUNT(*) AS Total_Records
FROM Silver.Payments_Review
GROUP BY Missing_Claim_ID;


-----flag repeated payments without deleting them.
WITH Payment_Duplicates AS
(
    SELECT
        Claim_ID,
        Paid_Amount,
        COUNT(*) AS Occurrences
    FROM Silver.Payments_Review
    WHERE Missing_Claim_ID = 0
    GROUP BY
        Claim_ID,
        Paid_Amount
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*) AS Duplicate_Payment_Groups,
    SUM(Occurrences - 1) AS Additional_Payment_Rows
FROM Payment_Duplicates;


---Add the column
ALTER TABLE Silver.Payments_Review
ADD Potential_Duplicate_Payment BIT NULL;



----Populate the flag
WITH Payment_Counts AS
(
    SELECT
        Claim_ID,
        Paid_Amount,
        COUNT(*) AS Occurrences
    FROM Silver.Payments_Review
    WHERE Missing_Claim_ID = 0
    GROUP BY Claim_ID, Paid_Amount
)
UPDATE p
SET Potential_Duplicate_Payment =
    CASE
        WHEN p.Missing_Claim_ID = 1 THEN NULL
        WHEN c.Occurrences > 1 THEN 1
        ELSE 0
    END
FROM Silver.Payments_Review p
LEFT JOIN Payment_Counts c
    ON p.Claim_ID = c.Claim_ID
   AND (
       p.Paid_Amount = c.Paid_Amount
       OR (p.Paid_Amount IS NULL AND c.Paid_Amount IS NULL)
   );


----The number flagged 1 may exceed 690 because it includes the first occurrence in each repeated group.
SELECT
    Potential_Duplicate_Payment,
    COUNT(*) AS Total_Records
FROM Silver.Payments_Review
GROUP BY Potential_Duplicate_Payment;



---our Silver.Payments_Review table already has Paid_Amount converted to DECIMAL.


ALTER TABLE Silver.Payments_Review
ADD
    Missing_Payment_Amount BIT NULL,
    Negative_Payment BIT NULL,
    Zero_Payment BIT NULL;

UPDATE Silver.Payments_Review
SET
    Missing_Payment_Amount =
        CASE
            WHEN Paid_Amount IS NULL THEN 1
            ELSE 0
        END,

    Negative_Payment =
        CASE
            WHEN Paid_Amount < 0 THEN 1
            ELSE 0
        END,

    Zero_Payment =
        CASE
            WHEN Paid_Amount = 0 THEN 1
            ELSE 0
        END;
    
    
    SELECT
    SUM(CASE WHEN Missing_Payment_Amount = 1 THEN 1 ELSE 0 END)
        AS Missing_Amounts,

    SUM(CASE WHEN Negative_Payment = 1 THEN 1 ELSE 0 END)
        AS Negative_Amounts,

    SUM(CASE WHEN Zero_Payment = 1 THEN 1 ELSE 0 END)
        AS Zero_Amounts

FROM Silver.Payments_Review;

---Identify data type 
SELECT
    COLUMN_NAME,
    DATA_TYPE,
    CHARACTER_MAXIMUM_LENGTH
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'Silver'
  AND TABLE_NAME = 'Claims_Header'
ORDER BY ORDINAL_POSITION;


----This preserves the original text values for comparison.
ALTER TABLE Silver.Claims_Header
ADD
    Clean_Billed_Amount DECIMAL(18,2) NULL,
    Clean_Service_Date DATE NULL;


----//This converts:

--4528.79 → 4528.79---
---$4,528.79 → 4528.79
--(4826.97) → -4826.97
---N/A → NULL//---


UPDATE Silver.Claims_Header
SET Clean_Billed_Amount =
    TRY_CONVERT(
        DECIMAL(18,2),
        CASE
            WHEN TRIM(Billed_Amount) LIKE '(%)'
            THEN '-' + REPLACE(
                REPLACE(
                    REPLACE(
                        REPLACE(TRIM(Billed_Amount),
                            '(', ''),
                        ')', ''),
                    ',', ''),
                '$', '')
            ELSE REPLACE(
                REPLACE(TRIM(Billed_Amount), '$', ''),
                ',', '')
        END
    );


--This attempts to convert common date formats.
UPDATE Silver.Claims_Header
SET Clean_Service_Date =
    COALESCE(
        TRY_CONVERT(DATE, TRIM(Service_Date), 23),
        TRY_CONVERT(DATE, TRIM(Service_Date), 101),
        TRY_CONVERT(DATE, TRIM(Service_Date), 105),
        TRY_CONVERT(DATE, TRIM(Service_Date), 111)
    );

---Verify Conversions
SELECT TOP 2000
    Claim_ID,
    Billed_Amount,
    Clean_Billed_Amount,
    Service_Date,
    Clean_Service_Date
FROM Silver.Claims_Header;


-- Confirm that all six Silver objects exist before executing the Gold scripts.
USE Healthcare_Analytics;
SELECT s.name AS Schema_Name, t.name AS Table_Name,
       SUM(p.rows) AS Total_Rows
FROM sys.tables t
JOIN sys.schemas s ON t.schema_id = s.schema_id
JOIN sys.partitions p ON t.object_id = p.object_id
WHERE s.name = 'Silver' AND p.index_id IN (0, 1)
GROUP BY s.name, t.name ORDER BY t.name;


----This identifies repeated Claim IDs and 
---shows whether their billed amounts or service dates differ.
SELECT
    UPPER(TRIM(Claim_ID)) AS Claim_ID,
    COUNT(*) AS Record_Count,
    COUNT(DISTINCT Clean_Billed_Amount)
        AS Distinct_Billed_Amounts,
    COUNT(DISTINCT Clean_Service_Date)
        AS Distinct_Service_Dates
FROM Silver.Claims_Header
WHERE NULLIF(TRIM(Claim_ID), '') IS NOT NULL
GROUP BY UPPER(TRIM(Claim_ID))
HAVING COUNT(*) > 1
ORDER BY Record_Count DESC;


-----Count claims with conflicting billed amounts:
SELECT COUNT(*) AS Claims_With_Conflicting_Amounts
FROM
(
    SELECT
        UPPER(TRIM(Claim_ID)) AS Claim_ID
    FROM Silver.Claims_Header
    WHERE NULLIF(TRIM(Claim_ID), '') IS NOT NULL
    GROUP BY UPPER(TRIM(Claim_ID))
    HAVING COUNT(DISTINCT Clean_Billed_Amount) > 1
) AS Conflicts; 