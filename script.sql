ALTER SESSION SET NLS_DATE_FORMAT = 'DD/MM/YYYY';
ALTER SESSION SET NLS_TERRITORY = 'CHILE';
ALTER SESSION SET NLS_DATE_LANGUAGE = 'SPANISH';
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = ',.';

TRUNCATE TABLE RESUMEN_COMPRA_AVANCE_PUNTOS;

-- Caso 1: Reporteria de clientes con mayor actividad
-- El objetivo es listar a clientes con tarjetas con un minimo N de transacciones
-- y al menos un avance o super avance durante el año anterior al de ejecución
SELECT
    INITCAP(TRIM(c.pnombre) || ' ' || TRIM(c.appaterno) || NVL2(c.apmaterno, ' ' || TRIM(c.apmaterno), '')) AS "Nombre Cliente",
    TO_CHAR(c.numrun, 'FM99G999G999') || '-' || UPPER(c.dvrun) AS "RUT Cliente",
    TO_CHAR(c.fecha_inscripcion, 'MON-YYYY') AS "Fecha Inscripción",
    CASE
        WHEN c.cod_region IN (1, 2, 3, 4, 15) THEN 'Zona Norte'
        WHEN c.cod_region IN (5, 6, 7, 8, 13, 16) THEN 'Zona Centro'
        WHEN c.cod_region IN (9, 10, 11, 12, 14) THEN 'Zona Sur'
        ELSE 'Sin Clasificar'
    END AS "Zona cliente",
    tip_c.nombre_tipo_cliente AS "Tipo cliente",
    COUNT(ttc.nro_transaccion) AS "Transacciones",
    tar_c.nro_tarjeta AS "Número tarjeta",
    TO_CHAR(tar_c.cupo_compra, 'FM$99G999G990') AS "Cupo compra",
    TO_CHAR(tar_c.cupo_disp_compra, 'FM$99G999G990') AS "Cupo disponible",
    NVL(ROUND(tar_c.cupo_disp_compra / NULLIF(tar_c.cupo_compra, 0) * 100), 0) AS "Disponibilidad %"

-- Jerarquía: CLIENTE -> TIPO_CLIENTE/TARJETA_CLIENTE -> TRANSACCION
FROM CLIENTE c
JOIN TIPO_CLIENTE tip_c ON c.cod_tipo_cliente = tip_c.cod_tipo_cliente
JOIN TARJETA_CLIENTE tar_c ON tar_c.numrun = c.numrun
JOIN TRANSACCION_TARJETA_CLIENTE ttc ON ttc.nro_tarjeta = tar_c.nro_tarjeta

-- Filtro del año anterior y subconsulta con operador SET (INTERSECT)
-- para exigir a la vez un mínimo de transacciones y avances respectivamente
WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = EXTRACT(YEAR FROM SYSDATE) - 1
    AND tar_c.nro_tarjeta IN (
        SELECT nro_tarjeta
        FROM TRANSACCION_TARJETA_CLIENTE
        WHERE EXTRACT(YEAR FROM fecha_transaccion) = EXTRACT(YEAR FROM SYSDATE) - 1
        GROUP BY nro_tarjeta
        HAVING COUNT(*) >= &NUM_MIN_TRANSACCIONES
        INTERSECT
        SELECT t.nro_tarjeta
        FROM TRANSACCION_TARJETA_CLIENTE t
        JOIN TIPO_TRANSACCION_TARJETA tt ON t.cod_tptran_tarjeta = tt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM t.fecha_transaccion) = EXTRACT(YEAR FROM SYSDATE) - 1
            AND tt.nombre_tptran_tarjeta IN ('Avance en Efectivo', 'Súper Avance en Efectivo')
    )
GROUP BY c.pnombre, c.appaterno, c.apmaterno, c.numrun, c.dvrun, c.fecha_inscripcion, c.cod_region, tip_c.nombre_tipo_cliente, tar_c.nro_tarjeta, tar_c.cupo_compra, tar_c.cupo_disp_compra
ORDER BY COUNT(ttc.nro_transaccion) DESC, "Zona cliente" ASC, "Nombre Cliente" ASC;


-- Caso 2: Resumen de compras por cliente
-- El objetivo es listar a clientes con sus registros de transacciones durante el año anterior al de ejecución
-- que contengan al menos una tarjeta y que se hayan inscrito en los ultimos 10 años excluyendo el actual
INSERT INTO RESUMEN_COMPRA_AVANCE_PUNTOS (
    run_cliente,
    nombre_cliente,
    monto_compras_avances,
    categorizacion_cliente,
    puntos
)
SELECT
    TO_CHAR(c.numrun, 'FM09G999G999') || '-' || c.dvrun AS "RUN_CLIENTE",
    INITCAP(TRIM(c.pnombre) || NVL2(c.snombre, ' ' || TRIM(c.snombre), '') || ' ' || TRIM(c.appaterno) || NVL2(c.apmaterno, ' ' || TRIM(c.apmaterno), '')) AS "NOMBRE_CLIENTE",
    TO_CHAR(NVL(SUM(ttc.monto_total_transaccion), 0), 'FM$99G999G990') AS "MONTO_COMPRAS_AVANCES",
    CASE
        WHEN NVL(SUM(ttc.monto_total_transaccion), 0) < 100000 THEN 'SIN CATEGORIA'
        WHEN NVL(SUM(ttc.monto_total_transaccion), 0) <= 1000000 THEN 'BRONCE'
        WHEN NVL(SUM(ttc.monto_total_transaccion), 0) <= 4000000 THEN 'PLATA'
        WHEN NVL(SUM(ttc.monto_total_transaccion), 0) <= 8000000 THEN 'SILVER'
        WHEN NVL(SUM(ttc.monto_total_transaccion), 0) <= 15000000 THEN 'GOLD'
        ELSE 'PLATINUM'
    END AS "CATEGORIZACION_CLIENTE",
    0 AS "PUNTOS"

-- Jerarquía: CLIENTE -> TARJETA_CLIENTE -(LEFT para incluir a todos los con tarjeta)-> TRANSACCION
FROM CLIENTE c
JOIN TARJETA_CLIENTE tt ON c.numrun = tt.numrun
LEFT JOIN TRANSACCION_TARJETA_CLIENTE ttc ON tt.nro_tarjeta = ttc.nro_tarjeta
    -- Filtro del año anterior dentro de Cláusula ON para conservar clientes sin movimientos
    AND EXTRACT(YEAR FROM ttc.fecha_transaccion) = EXTRACT(YEAR FROM SYSDATE) - 1
-- Filtro para clientes inscritos en los ultimos 10 años excluyendo el actual
WHERE EXTRACT(YEAR FROM c.fecha_inscripcion) BETWEEN EXTRACT(YEAR FROM SYSDATE) - 10 AND EXTRACT(YEAR FROM SYSDATE) - 1
GROUP BY c.numrun, c.dvrun, c.pnombre, c.snombre, c.appaterno, c.apmaterno;

COMMIT;

SELECT * FROM RESUMEN_COMPRA_AVANCE_PUNTOS
ORDER BY nombre_cliente;

-- Caso 3: Cálculo y actualización de puntos
-- El objetivo es asignar 250 puntos por cada $10.000 acumulados (proporcional y redondeado)
-- únicamente a clientes categorizados que posean al menos una tarjeta con cupo >= $1.000.000
UPDATE RESUMEN_COMPRA_AVANCE_PUNTOS rcap

-- Subconsulta correlacionada por rut para sumar las transacciones del año anterior
-- de todas las tarjetas del cliente y calcular su puntaje
SET rcap.puntos = NVL((
    SELECT ROUND((SUM(ttc.monto_total_transaccion) / 10000) * 250)
    FROM CLIENTE c
    JOIN TARJETA_CLIENTE tc ON c.numrun = tc.numrun
    JOIN TRANSACCION_TARJETA_CLIENTE ttc ON tc.nro_tarjeta = ttc.nro_tarjeta
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = EXTRACT(YEAR FROM SYSDATE) - 1
        AND TO_CHAR(c.numrun, 'FM09G999G999') || '-' || c.dvrun = rcap.run_cliente
    GROUP BY c.numrun
), 0)

-- excluye 'SIN CATEGORIA' y verifica mediante subconsulta
-- que el cliente tenga al menos una tarjeta con cupo de compra mayor o igual al millón
WHERE categorizacion_cliente != 'SIN CATEGORIA'
    AND rcap.run_cliente IN (
        SELECT TO_CHAR(c.numrun, 'FM09G999G999') || '-' || c.dvrun
        FROM CLIENTE c
        JOIN TARJETA_CLIENTE tc ON c.numrun = tc.numrun
        WHERE tc.cupo_compra >= 1000000
    );

COMMIT;

SELECT * FROM RESUMEN_COMPRA_AVANCE_PUNTOS
ORDER BY nombre_cliente;
