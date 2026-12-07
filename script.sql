ALTER SESSION SET NLS_DATE_FORMAT='DD/MM/RRRR';

-- Sinonimos
CREATE OR REPLACE SYNONYM syn_trabajador FOR trabajador;
CREATE OR REPLACE SYNONYM syn_bono_antiguedad FOR bono_antiguedad;
CREATE OR REPLACE SYNONYM syn_tickets_concierto FOR tickets_concierto;
CREATE OR REPLACE SYNONYM syn_bono_escolar FOR bono_escolar;

-- Caso 1: Simulacion de aumentos de sueldo
-- El objetivo de la consulta es simular las bonificaciones asignadas a cada trabajador
-- en funcion de los tickets que haya vendido y los años de antiguedad que tenga.
INSERT INTO detalle_bonificaciones_trabajador (
	    num,
	    rut,
	    nombre_trabajador,
	    sueldo_base,
	    num_ticket,
	    direccion,
	    sistema_salud,
	    monto,
	    bonif_x_ticket,
	    simulacion_x_ticket,
	    simulacion_antiguedad
)
SELECT
    SEQ_DET_BONIF.NEXTVAL AS "NUM",
    datos.rut AS "RUT",
    datos.nombre_trabajador AS "NOMBRE_TRABAJADOR",
    TO_CHAR(datos.sueldo_base, 'FM$99G999G990') AS "SUELDO_BASE",
    datos.num_ticket AS "NUM_TICKET",
    datos.direccion AS "DIRECCIÓN",
    datos.sistema_salud AS "SISTEMA_SALUD",
    TO_CHAR(datos.monto_num, 'FM$99G999G990') AS "MONTO",
    TO_CHAR(datos.bonif_num, 'FM$99G999G990') AS "BONIF_X_TICKET",
    TO_CHAR(datos.sueldo_base + datos.bonif_num, 'FM$99G999G990') AS "SIMULACIÓN_X_TICKET",
    TO_CHAR(datos.sim_antiguedad_num, 'FM$99G999G990') AS "SIMULACIÓN_ANTIGUEDAD"

-- Lógica en subconsulta (con alias datos) para reutilizar columnas y mantener todo jerarquicamente ordenado
FROM (
    SELECT
        t.numrut || '-' || UPPER(t.dvrut) AS rut,
        INITCAP(t.nombre || ' ' || t.appaterno || ' ' || t.apmaterno) AS nombre_trabajador,
        t.sueldo_base,
        NVL(TO_CHAR(tc.nro_ticket), 'No hay info') AS num_ticket,
        INITCAP(t.direccion) AS direccion,
        UPPER(i.nombre_isapre) AS sistema_salud,
        NVL(tc.monto_ticket, 0) AS monto_num,
        NVL(tc.bonif_num, 0) AS bonif_num,
        ROUND(t.sueldo_base * (1 + ba.porcentaje)) AS sim_antiguedad_num
        
    -- Jerarquia: TRABAJADOR -> TICKETS_CONCIERTO / ISAPRE -> BONO_ANTIGUEDAD
    FROM syn_trabajador t
    -- LEFT JOIN para incluir a trabajadores tengan o no tickets vendidos,
    -- pero con descuento de plan salud mayor al 4% y menor de 50 años.
    LEFT JOIN (
        SELECT
            numrut_t,
            nro_ticket,
            monto_ticket,
            CASE
                WHEN monto_ticket <= 50000 THEN 0
                WHEN monto_ticket <= 100000 THEN ROUND(monto_ticket * 0.05)
                ELSE ROUND(monto_ticket * 0.07)
            END AS bonif_num
        FROM syn_tickets_concierto
    ) tc ON t.numrut = tc.numrut_t
    JOIN isapre i ON t.cod_isapre = i.cod_isapre
    JOIN syn_bono_antiguedad ba ON TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecing) / 12)
        BETWEEN ba.limite_inferior AND ba.limite_superior
    WHERE i.porc_descto_isapre > 4
      AND NVL(TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecnac) / 12), 0) < 50
    -- Orden ingresado en subconsulta porque luego las columnas numericas se vuelven texto con formato
    ORDER BY NVL(tc.monto_ticket, 0) DESC, nombre_trabajador ASC
) datos;

COMMIT;

SELECT * FROM detalle_bonificaciones_trabajador;


-- Caso 2: Simulacion de aumento de sueldo
-- Según el nivel academico del trabajador, se le aumentará un %
CREATE OR REPLACE VIEW V_AUMENTOS_ESTUDIO AS
SELECT
    TO_CHAR(t.numrut, 'FM99G999G999') AS "RUT_TRABAJADOR",
    INITCAP(t.nombre || ' ' || t.appaterno || ' ' || t.apmaterno) AS "TRABAJADOR",
    UPPER(be.descrip) AS "DESCRIP",
    TO_CHAR(be.porc_bono, 'FM0000009') AS "PCT_ESTUDIOS",
    t.sueldo_base AS "SUELDO_ACTUAL",
    ROUND(t.sueldo_base * (be.porc_bono / 100)) AS "AUMENTO",
    TO_CHAR(ROUND(t.sueldo_base * (1 + be.porc_bono / 100)), 'FM$99G999G999') AS "SUELDO_AUMENTADO"
FROM syn_trabajador t
JOIN syn_bono_escolar be ON t.id_escolaridad_t = be.id_escolar
JOIN tipo_trabajador tt ON t.id_categoria_t = tt.id_categoria
-- Filtro de trabajadores con rol de cajero y con 1 o 2 cargas familiares
WHERE tt.desc_categoria = 'CAJERO'
    AND t.numrut IN (
        SELECT numrut_t
        FROM asignacion_familiar
        GROUP BY numrut_t
        HAVING COUNT(*) IN (1, 2)
    )
WITH READ ONLY;

SELECT * FROM V_AUMENTOS_ESTUDIO ORDER BY 4, 1;


-- Consultas a las cuales se les agregan los indices pedidos
SELECT numrut, fecnac, t.nombre, appaterno, t.apmaterno
FROM trabajador t
JOIN isapre i ON t.cod_isapre = i.cod_isapre
WHERE t.apmaterno = 'CASTILLO'
ORDER BY 3;

SELECT numrut, fecnac, t.nombre, appaterno, t.apmaterno
FROM trabajador t
JOIN isapre i ON t.cod_isapre = i.cod_isapre
WHERE UPPER(t.apmaterno) = 'CASTILLO'
ORDER BY 3;

CREATE INDEX idx_trab_apmaterno ON trabajador(apmaterno);

CREATE INDEX idx_trab_apmaterno_upper ON trabajador(UPPER(apmaterno));