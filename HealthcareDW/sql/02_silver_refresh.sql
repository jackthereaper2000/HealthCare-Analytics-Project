DROP TABLE IF EXISTS Silver.Claims_Header;
WITH Cleaned AS (
 SELECT UPPER(TRIM(Claim_ID)) Claim_ID, UPPER(TRIM(Member_ID)) Member_ID,
  UPPER(TRIM(Provider_ID)) Provider_ID, TRIM(Payer) Payer, TRIM(Specialty) Specialty,
  TRY_CONVERT(DECIMAL(12,2), REPLACE(REPLACE(Billed_Amount,'$',''),',','')) Billed_Amount,
  UPPER(TRIM(Claim_Status)) Claim_Status,
  TRY_CONVERT(DATE, NULLIF(TRIM(Service_Date),'')) Service_Date
 FROM Bronze.Bronze_Claims_Header),
Ranked AS (
 SELECT *, ROW_NUMBER() OVER (PARTITION BY Claim_ID ORDER BY Service_Date DESC) rn FROM Cleaned)
SELECT Claim_ID, Member_ID, Provider_ID, Payer, Specialty, Billed_Amount, Claim_Status, Service_Date
INTO Silver.Claims_Header FROM Ranked WHERE rn = 1 AND Claim_ID <> '';

DROP TABLE IF EXISTS Silver.Members;
WITH Cleaned AS (
 SELECT UPPER(TRIM(Member_ID)) Member_ID, TRIM(Member_Name) Member_Name,
  TRY_CONVERT(DATE, NULLIF(TRIM(DOB),'')) DOB, UPPER(TRIM(State)) State, TRIM(Payer) Payer
 FROM Bronze.Bronze_Members),
Ranked AS (
 SELECT *, ROW_NUMBER() OVER (PARTITION BY Member_ID ORDER BY DOB DESC) rn FROM Cleaned)
SELECT Member_ID, Member_Name, DOB, State, Payer
INTO Silver.Members FROM Ranked WHERE rn = 1 AND Member_ID <> '';

DROP TABLE IF EXISTS Silver.Providers;
WITH Cleaned AS (
 SELECT UPPER(TRIM(Provider_ID)) Provider_ID, TRIM(Specialty) Specialty,
  CASE WHEN LEN(TRIM(NPI)) = 10 AND TRIM(NPI) NOT LIKE '%[^0-9]%' THEN TRIM(NPI) END NPI
 FROM Bronze.Bronze_Providers),
Ranked AS (
 SELECT *, ROW_NUMBER() OVER (PARTITION BY Provider_ID ORDER BY NPI DESC) rn FROM Cleaned)
SELECT Provider_ID, Specialty, NPI
INTO Silver.Providers FROM Ranked WHERE rn = 1 AND Provider_ID <> '';

DROP TABLE IF EXISTS Silver.Payments;
SELECT DISTINCT UPPER(TRIM(Claim_ID)) Claim_ID,
 TRY_CONVERT(DECIMAL(12,2), REPLACE(REPLACE(Paid_Amount,'$',''),',','')) Paid_Amount
INTO Silver.Payments FROM Bronze.Bronze_Payments WHERE TRIM(Claim_ID) <> '';

DROP TABLE IF EXISTS Silver.Denials;
WITH Cleaned AS (
 SELECT UPPER(TRIM(Denial_ID)) Denial_ID, UPPER(TRIM(Claim_ID)) Claim_ID,
  TRIM(Denial_Category) Denial_Category
 FROM Bronze.Bronze_Denials),
Ranked AS (
 SELECT *, ROW_NUMBER() OVER (PARTITION BY Denial_ID ORDER BY Claim_ID) rn FROM Cleaned)
SELECT Denial_ID, Claim_ID, Denial_Category
INTO Silver.Denials FROM Ranked WHERE rn = 1 AND Claim_ID <> '';
