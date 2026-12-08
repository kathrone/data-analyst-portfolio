/*
 * Проект: Анализ рынка недвижимости Санкт-Петербурга и Ленинградской области
 * Описание: Решение ad hoc задач по времени активности объявлений и сезонности рынка (PostgreSQL)
 * Автор: Маликов Тимур
 */

-- =============================================================================
-- Задача 1. Время активности объявлений в Санкт-Петербурге и Ленинградской области
-- =============================================================================

-- Определяем границы аномальных значений (1-й и 99-й перцентили)
WITH limits AS (
    SELECT
        PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY total_area) AS total_area_limit,
        PERCENTILE_DISC(0.99) WITHIN GROUP (ORDER BY rooms) AS rooms_limit,
        PERCENTILE_DISC(0.99) WITHIN GROUP (ORDER BY balcony) AS balcony_limit,
        PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY ceiling_height) AS ceiling_height_limit_h,
        PERCENTILE_CONT(0.01) WITHIN GROUP (ORDER BY ceiling_height) AS ceiling_height_limit_l
    FROM real_estate.flats
),
-- Отбираем идентификаторы объектов без экстремальных выбросов (сохраняя NULL)
filtered_id AS (
    SELECT id
    FROM real_estate.flats
    WHERE total_area < (SELECT total_area_limit FROM limits)
      AND (rooms < (SELECT rooms_limit FROM limits) OR rooms IS NULL)
      AND (balcony < (SELECT balcony_limit FROM limits) OR balcony IS NULL)
      AND (
          (ceiling_height < (SELECT ceiling_height_limit_h FROM limits)
           AND ceiling_height > (SELECT ceiling_height_limit_l FROM limits))
          OR ceiling_height IS NULL
      )
),
-- Подготовка данных: сегментация по региону и сроку экспозиции, расчёт цены за м²
prepared_data AS (
    SELECT
        a.id,
        CASE
            WHEN c.city = 'Санкт-Петербург' THEN 'Санкт-Петербург'
            ELSE 'Ленинградская область'
        END AS location_group,
        CASE
            WHEN a.days_exposition BETWEEN 1 AND 30 THEN 'около одного месяца'
            WHEN a.days_exposition BETWEEN 31 AND 90 THEN 'от одного до трёх месяцев'
            WHEN a.days_exposition BETWEEN 91 AND 180 THEN 'от трёх месяцев до полугода'
            WHEN a.days_exposition >= 181 THEN 'более полугода'
            ELSE 'без категории (активно)'
        END AS exposition_category,
        (a.last_price / f.total_area) AS price_per_sqm,
        f.total_area,
        f.rooms,
        f.balcony
    FROM real_estate.advertisement AS a
    JOIN real_estate.flats AS f ON a.id = f.id
    JOIN real_estate.type AS t ON f.type_id = t.type_id
    JOIN real_estate.city AS c ON f.city_id = c.city_id
    WHERE t.type = 'город'
      AND EXTRACT(YEAR FROM a.first_day_exposition) BETWEEN 2015 AND 2018
      AND a.id IN (SELECT id FROM filtered_id)
)
-- Итоговая группировка и расчёт ключевых метрик по регионам и категориям активности
SELECT
    location_group,
    exposition_category,
    COUNT(id) AS ads_count,
    ROUND((COUNT(id) * 100.0 / SUM(COUNT(id)) OVER (PARTITION BY location_group))::numeric, 2) AS group_share_pct,
    ROUND(AVG(price_per_sqm)::numeric, 2) AS avg_price_per_sqm,
    ROUND(AVG(total_area)::numeric, 2) AS avg_total_area,
    ROUND(AVG(rooms)::numeric, 2) AS avg_rooms,
    ROUND(AVG(COALESCE(balcony, 0))::numeric, 2) AS avg_balcony
FROM prepared_data
GROUP BY location_group, exposition_category
ORDER BY location_group, ads_count DESC;


-- =============================================================================
-- Задача 2. Сезонность публикаций и снятий объявлений (2015–2018)
-- =============================================================================

WITH limits AS (
    SELECT
        PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY total_area) AS total_area_limit,
        PERCENTILE_DISC(0.99) WITHIN GROUP (ORDER BY rooms) AS rooms_limit,
        PERCENTILE_DISC(0.99) WITHIN GROUP (ORDER BY balcony) AS balcony_limit,
        PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY ceiling_height) AS ceiling_height_limit_h,
        PERCENTILE_CONT(0.01) WITHIN GROUP (ORDER BY ceiling_height) AS ceiling_height_limit_l
    FROM real_estate.flats
),
filtered_id AS (
    SELECT id
    FROM real_estate.flats
    WHERE total_area < (SELECT total_area_limit FROM limits)
      AND (rooms < (SELECT rooms_limit FROM limits) OR rooms IS NULL)
      AND (balcony < (SELECT balcony_limit FROM limits) OR balcony IS NULL)
      AND (
          (ceiling_height < (SELECT ceiling_height_limit_h FROM limits)
           AND ceiling_height > (SELECT ceiling_height_limit_l FROM limits))
          OR ceiling_height IS NULL
      )
),
base_data AS (
    SELECT
        a.id,
        EXTRACT(MONTH FROM a.first_day_exposition) AS month_published,
        CASE
            WHEN a.days_exposition IS NOT NULL
            THEN EXTRACT(MONTH FROM (a.first_day_exposition + a.days_exposition * INTERVAL '1 day'))
            ELSE NULL
        END AS month_closed,
        (a.last_price / f.total_area) AS price_per_sqm,
        f.total_area
    FROM real_estate.advertisement AS a
    JOIN real_estate.flats AS f ON a.id = f.id
    JOIN real_estate.type AS t ON f.type_id = t.type_id
    WHERE t.type = 'город'
      AND EXTRACT(YEAR FROM a.first_day_exposition) BETWEEN 2015 AND 2018
      AND a.id IN (SELECT id FROM filtered_id)
),
published_stats AS (
    SELECT
        month_published AS month,
        COUNT(id) AS count_published,
        ROUND((COUNT(id)::numeric / SUM(COUNT(id)) OVER ()) * 100, 2) AS pct_published,
        ROUND(AVG(price_per_sqm)::numeric, 2) AS avg_price_published,
        ROUND(AVG(total_area)::numeric, 2) AS avg_area_published
    FROM base_data
    GROUP BY month_published
),
closed_stats AS (
    SELECT
        month_closed AS month,
        COUNT(id) AS count_closed,
        ROUND((COUNT(id)::numeric / SUM(COUNT(id)) OVER ()) * 100, 2) AS pct_closed,
        ROUND(AVG(price_per_sqm)::numeric, 2) AS avg_price_closed,
        ROUND(AVG(total_area)::numeric, 2) AS avg_area_closed
    FROM base_data
    WHERE month_closed IS NOT NULL
    GROUP BY month_closed
)
SELECT
    COALESCE(p.month, c.month) AS month,
    p.count_published,
    p.pct_published,
    p.avg_price_published,
    p.avg_area_published,
    c.count_closed,
    c.pct_closed,
    c.avg_price_closed,
    c.avg_area_closed
FROM published_stats AS p
FULL JOIN closed_stats AS c ON p.month = c.month
ORDER BY month;
