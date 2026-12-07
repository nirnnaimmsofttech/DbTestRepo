USE [MMST_V5_UAT_TG]
GO
/****** Object:  StoredProcedure [dbo].[LM_CalculateTDS]    Script Date: 07-12-2026 11:33:48 ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
-- =============================================
-- Author      : stebin
-- Description : Calculate Highest Applicable TDS based on Residential Status, PAN Status, Age, and Form 121
-- =============================================

ALTER PROCEDURE [dbo].[LM_CalculateTDS]
(
    @ReCalculatedInterest     DECIMAL(18,2),

    @PANStatus                VARCHAR(50),   -- OPERATIVE / INOPERATIVE
    @ResidentialStatus        VARCHAR(100),  -- RESIDENT / NRI / NRN
    @SpecifiedPersonDoc       BIT,           -- 1 = YES , 0 = NO
    @Form121                  BIT,           -- 1 = Submitted , 0 = Not Submitted

    @60Above                  BIT,           -- 1 = Age >= 60
    @FYInterest               DECIMAL(18,2), -- Accrued + Projected + Paid Interest
    @NCDType                  VARCHAR(50),   -- PUBLIC / PRIVATE
    @PANNumber                VARCHAR(10),

    -------------------------------------------------
    -- OUTPUTS
    -------------------------------------------------

    @HighestTaxAmount             DECIMAL(18,2) OUTPUT,
    @ApplicableTDSPercent         DECIMAL(18,2) OUTPUT,

    @TAXAsPerInOperative          DECIMAL(18,2) OUTPUT,
    @TAXAsPerResidentialStatus    DECIMAL(18,2) OUTPUT,
    @TAXAsPer206ABStatus          DECIMAL(18,2) OUTPUT,
    @TAXAsPer15G_HStatus          DECIMAL(18,2) OUTPUT,

    @RateInOperative              DECIMAL(18,2) OUTPUT,
    @RateResidential              DECIMAL(18,2) OUTPUT,
    @Rate206AB                    DECIMAL(18,2) OUTPUT,
    @Rate15GH                     DECIMAL(18,2) OUTPUT,

    @TDSRemark                    VARCHAR(50)   OUTPUT 
)
AS
BEGIN
    BEGIN TRY
        SET NOCOUNT ON;

        -------------------------------------------------------------
        -- 1. INITIALIZE OUTPUTS
        -------------------------------------------------------------
        SELECT
            @HighestTaxAmount          = 0,
            @ApplicableTDSPercent      = 0,

            @TAXAsPerInOperative       = 0,
            @TAXAsPerResidentialStatus = 0,
            @TAXAsPer206ABStatus       = 0,
            @TAXAsPer15G_HStatus       = 0,
            @RateInOperative           = 0,
            @RateResidential           = 0,
            @Rate206AB                 = 0,
            @Rate15GH                  = 0,
            @TDSRemark                 = '';

        -------------------------------------------------------------
        -- 2. TDS EXEMPTION CHECK
        -------------------------------------------------------------
        IF EXISTS
        (
            SELECT 1
            FROM LM_TDSExemption
            WHERE PANNumber = @PANNumber
              AND Status = 0
        )
        BEGIN
            SET @TDSRemark = 'TDS Exempted PAN';

            SELECT
                @HighestTaxAmount          AS HighestTaxAmount,
                @ApplicableTDSPercent      AS ApplicableTDSPercent,
                @TAXAsPerInOperative       AS TAXAsPerInOperative,
                @TAXAsPerResidentialStatus AS TAXAsPerResidentialStatus,
                @TAXAsPer206ABStatus       AS TAXAsPer206ABStatus,
                @TAXAsPer15G_HStatus       AS TAXAsPer15G_HStatus,
                @RateInOperative           AS RateInOperative,
                @RateResidential           AS RateResidential,
                @Rate206AB                 AS Rate206AB,
                @Rate15GH                  AS Rate15GH,
                @TDSRemark                 AS TDSRemark;

            RETURN;
        END;

        -------------------------------------------------------------
        -- 3. RESIDENTIAL STATUS: NON-RESIDENT => 20.8% (ALL CASES)
        -------------------------------------------------------------
        IF (
            UPPER(ISNULL(@ResidentialStatus, '')) LIKE '%NRI%'
            OR UPPER(ISNULL(@ResidentialStatus, '')) LIKE '%NRN%'
            OR UPPER(ISNULL(@ResidentialStatus, '')) LIKE '%NON-RESIDENT%'
            OR UPPER(ISNULL(@ResidentialStatus, '')) LIKE '%NON RESIDENT%'
        )
        BEGIN
            SET @RateResidential = 20.8;
            SET @TAXAsPerResidentialStatus = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@RateResidential / 100.0), 2);
        END;

        -------------------------------------------------------------
        -- 4. PAN STATUS: INOPERATIVE => 20% (INTEREST >= 10,000)
        -------------------------------------------------------------
        IF (
            UPPER(ISNULL(@PANStatus, '')) LIKE '%INOPERATIVE%'
            AND ISNULL(@FYInterest, 0) >= 10000
        )
        BEGIN
            SET @RateInOperative = 20.0;
            SET @TAXAsPerInOperative = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@RateInOperative / 100.0), 2);
        END;

        -------------------------------------------------------------
        -- 5. SPECIFIED PERSON U/S 206AB => 20%
        -------------------------------------------------------------
        IF (@SpecifiedPersonDoc = 1)
        BEGIN
            SET @Rate206AB = 20.0;
            SET @TAXAsPer206ABStatus = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@Rate206AB / 100.0), 2);
        END;

        -------------------------------------------------------------
        -- 6. FORM 121 (15G/15H) & OPERATIVE RULES (INDIAN RESIDENTS)
        -------------------------------------------------------------
        IF (ISNULL(@FYInterest, 0) >= 10000)
        BEGIN
            -- Form 121 Not Submitted => 10% across all ages
            IF (@Form121 = 0)
            BEGIN
                SET @Rate15GH = 10.0;
                SET @TAXAsPer15G_HStatus = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@Rate15GH / 100.0), 2);
            END
            -- Form 121 Submitted
            ELSE IF (@Form121 = 1)
            BEGIN
                -- Below 60 Years
                IF (@60Above = 0)
                BEGIN
                    IF (ISNULL(@FYInterest, 0) >= 400000)
                    BEGIN
                        SET @Rate15GH = 10.0;
                        SET @TAXAsPer15G_HStatus = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@Rate15GH / 100.0), 2);
                    END
                    ELSE -- 10,000 to < 4 Lakh
                    BEGIN
                        SET @Rate15GH = 0;
                        SET @TAXAsPer15G_HStatus = 0;
                    END
                END
                -- 60 Years or Above
                ELSE IF (@60Above = 1)
                BEGIN
                    IF (ISNULL(@FYInterest, 0) >= 1200000)
                    BEGIN
                        SET @Rate15GH = 10.0;
                        SET @TAXAsPer15G_HStatus = ROUND(ISNULL(@ReCalculatedInterest, 0) * (@Rate15GH / 100.0), 2);
                    END
                    ELSE -- 10,000 to < 12 Lakh
                    BEGIN
                        SET @Rate15GH = 0;
                        SET @TAXAsPer15G_HStatus = 0;
                    END
                END
            END
        END
        ELSE
        BEGIN
            -- Below 10,000 => 0% for Indian Residents
            SET @Rate15GH = 0;
            SET @TAXAsPer15G_HStatus = 0;
        END;

        -------------------------------------------------------------
        -- 7. HIGHEST TAX AMOUNT DETERMINATION
        -------------------------------------------------------------
        SELECT @HighestTaxAmount =
        (
            SELECT MAX(V)
            FROM
            (
                VALUES
                (ISNULL(@TAXAsPerResidentialStatus, 0)),
                (ISNULL(@TAXAsPerInOperative, 0)),
                (ISNULL(@TAXAsPer206ABStatus, 0)),
                (ISNULL(@TAXAsPer15G_HStatus, 0))
            ) AS VALUE(V)
        );

        -------------------------------------------------------------
        -- 8. APPLICABLE PERCENT & DESCRIPTIVE REMARK (<= 50 CHARS)
        -------------------------------------------------------------
        SELECT
            @ApplicableTDSPercent =
            CASE
                WHEN @HighestTaxAmount = @TAXAsPerResidentialStatus AND @TAXAsPerResidentialStatus > 0
                    THEN @RateResidential

                WHEN @HighestTaxAmount = @TAXAsPerInOperative AND @TAXAsPerInOperative > 0
                    THEN @RateInOperative

                WHEN @HighestTaxAmount = @TAXAsPer206ABStatus AND @TAXAsPer206ABStatus > 0
                    THEN @Rate206AB

                WHEN @HighestTaxAmount = @TAXAsPer15G_HStatus AND @TAXAsPer15G_HStatus > 0
                    THEN @Rate15GH

                ELSE 0
            END,

            @TDSRemark =
            CASE
                -- Non-Resident Winner: 20.8%
                WHEN @HighestTaxAmount = @TAXAsPerResidentialStatus AND @TAXAsPerResidentialStatus > 0
                    THEN 'Non-Resident (NRI/NRN) - 20.8% TDS Applicable'

                -- Inoperative PAN Winner: 20%
                WHEN @HighestTaxAmount = @TAXAsPerInOperative AND @TAXAsPerInOperative > 0
                    THEN 'PAN Inoperative - 20% TDS Applicable'

                -- Section 206AB Winner: 20%
                WHEN @HighestTaxAmount = @TAXAsPer206ABStatus AND @TAXAsPer206ABStatus > 0
                    THEN 'Specified Person u/s 206AB - 20% TDS Applicable'

                -- Form 15G Submitted, Age < 60, FY Interest >= 4 Lakh: 10%
                WHEN @HighestTaxAmount = @TAXAsPer15G_HStatus AND @TAXAsPer15G_HStatus > 0
                     AND @Form121 = 1 AND @60Above = 0 AND ISNULL(@FYInterest, 0) >= 400000
                    THEN 'Form 121 Submitted - FY Int >= 4L - 10% TDS'

                -- Form 15H Submitted, Age >= 60, FY Interest >= 12 Lakh: 10%
                WHEN @HighestTaxAmount = @TAXAsPer15G_HStatus AND @TAXAsPer15G_HStatus > 0
                     AND @Form121 = 1 AND @60Above = 1 AND ISNULL(@FYInterest, 0) >= 1200000
                    THEN 'Form 121 Submitted - FY Int >= 12L - 10% TDS'

                -- Form 15G/15H Not Submitted, FY Interest >= 10,000: 10%
                WHEN @HighestTaxAmount = @TAXAsPer15G_HStatus AND @TAXAsPer15G_HStatus > 0
                     AND @Form121 = 0 AND ISNULL(@FYInterest, 0) >= 10000
                    THEN 'Form 121 Not Submitted - 10% TDS Applicable'

                -- Form 15G Submitted, Age < 60, FY Interest 10,000 - 4 Lakh: 0%
                WHEN @Form121 = 1 AND @60Above = 0
                     AND ISNULL(@FYInterest, 0) >= 10000 AND ISNULL(@FYInterest, 0) < 400000
                    THEN 'Form 121 Submitted - FY Int < 4L - No TDS'

                -- Form 15H Submitted, Age >= 60, FY Interest 10,000 - 12 Lakh: 0%
                WHEN @Form121 = 1 AND @60Above = 1
                     AND ISNULL(@FYInterest, 0) >= 10000 AND ISNULL(@FYInterest, 0) < 1200000
                    THEN 'Form 121 Submitted - FY Int < 12L - No TDS'

                -- Below 10,000 for Indian Residents: 0%
                WHEN ISNULL(@FYInterest, 0) < 10000
                    THEN 'FY Interest Below 10,000 - No TDS Applicable'

                ELSE 'TDS Not Applicable'
            END;

        -------------------------------------------------------------
        -- 9. OUTPUT RESULT SET
        -------------------------------------------------------------
        SELECT
            @HighestTaxAmount          AS HighestTaxAmount,
            @ApplicableTDSPercent      AS ApplicableTDSPercent,

            @TAXAsPerInOperative       AS TAXAsPerInOperative,
            @TAXAsPerResidentialStatus AS TAXAsPerResidentialStatus,
            @TAXAsPer206ABStatus       AS TAXAsPer206ABStatus,
            @TAXAsPer15G_HStatus       AS TAXAsPer15G_HStatus,

            @RateInOperative           AS RateInOperative,
            @RateResidential           AS RateResidential,
            @Rate206AB                 AS Rate206AB,
            @Rate15GH                  AS Rate15GH,

            @TDSRemark                 AS TDSRemark;

    END TRY
    BEGIN CATCH
        EXEC SP_GetErrorInfo;
    END CATCH
END;
