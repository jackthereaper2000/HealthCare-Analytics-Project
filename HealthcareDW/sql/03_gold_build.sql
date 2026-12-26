DROP TABLE IF EXISTS Gold.Stg_Claims;
SELECT c.Claim_ID,
 ISNULL(NULLIF(c.Member_ID,''),'Unknown') Member_ID,
 ISNULL(NULLIF(c.Provider_ID,''),'Unknown') Provider_ID,
 CASE WHEN ISNULL(c.Payer,'') IN ('','NULL','N/A','CONFLICT') THEN 'Unknown' ELSE c.Payer END Payer,
 CASE WHEN ISNULL(c.Specialty,'') IN ('','NULL','N/A','CONFLICT') THEN 'Unknown' ELSE c.Specialty END Specialty,
 c.Billed_Amount, c.Claim_Status, c.Service_Date, p.Paid_Amount,
 CASE WHEN c.Claim_Status = 'DENIED' THEN 1 ELSE 0 END Is_Denied,
 CASE WHEN d.Claim_ID IS NULL THEN 0 ELSE 1 END Has_Denial_Record,
 CASE WHEN c.Billed_Amount < 0 THEN 1 ELSE 0 END Is_Negative_Billed,
 CASE WHEN p.Payment_Rows > 1 THEN 1 ELSE 0 END Has_Multiple_Payments
INTO Gold.Stg_Claims
FROM Silver.Claims_Header c
LEFT JOIN (SELECT Claim_ID, SUM(Paid_Amount) Paid_Amount, COUNT(*) Payment_Rows
 FROM Silver.Payments GROUP BY Claim_ID) p ON p.Claim_ID = c.Claim_ID
LEFT JOIN (SELECT DISTINCT Claim_ID FROM Silver.Denials) d ON d.Claim_ID = c.Claim_ID;

DROP TABLE IF EXISTS Gold.Dim_Member;
SELECT ROW_NUMBER() OVER (ORDER BY i.Member_ID) Member_Key, i.Member_ID, m.Member_Name, m.DOB, m.State
INTO Gold.Dim_Member
FROM (SELECT Member_ID FROM Gold.Stg_Claims UNION SELECT Member_ID FROM Silver.Members) i
LEFT JOIN Silver.Members m ON m.Member_ID = i.Member_ID;

DROP TABLE IF EXISTS Gold.Dim_Provider;
SELECT ROW_NUMBER() OVER (ORDER BY i.Provider_ID) Provider_Key, i.Provider_ID, p.NPI
INTO Gold.Dim_Provider
FROM (SELECT Provider_ID FROM Gold.Stg_Claims UNION SELECT Provider_ID FROM Silver.Providers) i
LEFT JOIN Silver.Providers p ON p.Provider_ID = i.Provider_ID;

DROP TABLE IF EXISTS Gold.Dim_Payer;
SELECT ROW_NUMBER() OVER (ORDER BY Payer) Payer_Key, Payer
INTO Gold.Dim_Payer FROM (SELECT DISTINCT Payer FROM Gold.Stg_Claims) x;

DROP TABLE IF EXISTS Gold.Dim_Specialty;
SELECT ROW_NUMBER() OVER (ORDER BY Specialty) Specialty_Key, Specialty
INTO Gold.Dim_Specialty FROM (SELECT DISTINCT Specialty FROM Gold.Stg_Claims) x;

DROP TABLE IF EXISTS Gold.Dim_Date;
WITH R AS (SELECT MIN(Service_Date) a, MAX(Service_Date) b FROM Gold.Stg_Claims),
N AS (SELECT TOP (SELECT DATEDIFF(DAY,a,b)+1 FROM R)
 ROW_NUMBER() OVER (ORDER BY (SELECT NULL))-1 n FROM sys.all_objects x CROSS JOIN sys.all_objects y),
D AS (SELECT DATEADD(DAY,n,a) Full_Date FROM N CROSS JOIN R)
SELECT CONVERT(INT, CONVERT(CHAR(8),Full_Date,112)) Date_Key, Full_Date,
 YEAR(Full_Date) Year_Num, MONTH(Full_Date) Month_Num, DATENAME(MONTH,Full_Date) Month_Name
INTO Gold.Dim_Date FROM D;

DROP TABLE IF EXISTS Gold.Fact_Claims;
SELECT s.Claim_ID, CONVERT(INT, CONVERT(CHAR(8),s.Service_Date,112)) Service_Date_Key,
 m.Member_Key, p.Provider_Key, y.Payer_Key, z.Specialty_Key,
 s.Claim_Status, s.Billed_Amount, s.Paid_Amount, s.Is_Denied, s.Has_Denial_Record,
 s.Is_Negative_Billed, s.Has_Multiple_Payments
INTO Gold.Fact_Claims
FROM Gold.Stg_Claims s
JOIN Gold.Dim_Member m ON m.Member_ID = s.Member_ID
JOIN Gold.Dim_Provider p ON p.Provider_ID = s.Provider_ID
JOIN Gold.Dim_Payer y ON y.Payer = s.Payer
JOIN Gold.Dim_Specialty z ON z.Specialty = s.Specialty;
