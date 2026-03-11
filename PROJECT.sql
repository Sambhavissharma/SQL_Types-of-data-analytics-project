use datawarehouse_analytics;
#------------------------------------------------------------------------------------------#
#CHANGES OVER TIME
#------------------------------------------------------------------------------------------#
select
Year(order_date) as order_year,
Month(order_date) as order_month,
sum(sales_amount) as total_sales,
count(distinct customer_key) as total_customers,
sum(quantity) as total_quantity
from fact_sales
where order_date is not null
and order_date <> ''
and trim(order_date) <> ''
group by year(order_date), Month(order_date)
order by year(order_date), Month(order_date);

#--------------------------------------------------------------------------------#
#ADVANCED AGGREGATIONS BY (CUMULATIVE ANALYSIS)
#--------------------------------------------------------------------------------#
#calculate total sales per month and total of sales over time
select
order_date,
total_sales,
sum(total_sales) over (order by order_date) as running_total_sales,
round(avg(avg_price) over (order by order_date),2) as moving_average_price
from
(
SELECT 
    DATE_FORMAT(order_date, '%Y-%m-%d') as order_date, 
    sum(sales_amount) as total_sales,
    avg(price) as avg_price
FROM fact_sales
where order_date is not null
and order_date <> ''
and trim(order_date) <> ''
GROUP BY DATE_FORMAT(order_date, '%Y-%m-%d') 
) as sales_summary;

#PERFORMANCE ANALYSIS#
#----------------------------------------------------------------------------------------------------#
# Analyze the yearly performance of products by comparing their sales to both the average sales
#performance of the product and the previous year's sales
#----------------------------------------------------------------------------------------------------#

with yearly_product_sales as (
select 
year(f.order_date) as order_year,
p.product_name,
sum(f.sales_amount) as current_sales
from fact_sales as f
left join dim_products as p
on f.product_key = p.product_key
where f.order_date is not null
group by
year(f.order_date),
p.product_name
)
select
order_year,
product_name,
current_sales,
round(avg(current_sales) over (partition by product_name),2) avg_sales,
current_sales - round(avg(current_sales) over (partition by product_name),2) as diff_avg ,
case when current_sales - round(avg(current_sales) over (partition by product_name),2) > 0 Then 'Above avg'
	 when current_sales - round(avg(current_sales) over (partition by product_name),2) < 0 Then 'Below avg'
     else 'Avg'
end avg_change,
#year over year analysis
lag(current_sales) over (partition by product_name order by order_year) as py_sales,
current_sales - lag(current_sales) over (partition by product_name order by order_year) as diff_py,
case when current_sales - lag(current_sales) over (partition by product_name) > 0 Then 'Increase'
	 when current_sales - lag(current_sales) over (partition by product_name) < 0 Then 'Decrease'
     else  'NO CHANGE'
end py_change
from yearly_product_sales
order by product_name, order_year;

#-----------------------------------------------------------------------------------------------------#
#PART-TO-WHOLE-ANALYSIS (Proportional Analysis)
#-----------------------------------------------------------------------------------------------------#

#Which category contribute the most to overall sales?
with category_sales as(
select
category,
sum(sales_amount) total_sales
from fact_sales as f
left join dim_products as p
on p.product_key = f.product_key
group by category)

select
category,
total_sales,
sum(total_sales) over () overall_sales,
concat(round((cast(total_sales as float) / sum(total_sales) over ())* 100,2), '%') as percentage_of_total
from category_sales
order by total_sales desc;

#------------------------------------------------------------------------------------------------------------------#
#Data segmentation
#------------------------------------------------------------------------------------------------------------------#
#segment products into cost ranges and count how many products fall into each segment
with product_segments as( 
select
product_key,
product_name,
cost, 
case when cost < 100 then 'Below 100'
	 when cost between 100 and 500 then '100-500'
     when cost between 500 and 1000 then '500-1000'
     else 'above 1000'
end cost_range
from dim_products)

select
cost_range,
count(product_key) as total_products
from product_segments
group by cost_range
order by total_products desc;

#Group customers into 3 segments based on their spending behaviour
# VIP: customer with atleast 12 month of history and spending more than $5000
# Regular: spending $5000 or less
# New: customer with a lifespand less than 12months
#and find the total no of customers by each group

with customer_spending as (
select
c.customer_key,
sum(f.sales_amount) as total_spending,
min(order_date) as first_order,
max(order_date) as last_order,
timestampdiff(month, min(order_date), max(order_date)) as lifespan
from fact_sales as f
left join dim_customers as c
on f.customer_key = c.customer_key
group by c.customer_key
)

SELECT
customer_segment,
COUNT(customer_key) AS total_customers 
FROM (
SELECT
customer_key,
CASE 
WHEN lifespan >= 12 AND total_spending > 5000 THEN 'VIP'
WHEN lifespan >= 12 AND total_spending <= 5000 THEN 'Regular'
ELSE 'New'
END AS customer_segment
FROM customer_spending
) AS segment_data 
GROUP BY customer_segment
ORDER BY total_customers DESC;

############################################################
#customer report
############################################################
#purpose:
--- This report consolidates key customer metrics and behaviors
#Higlights:
#1. Gathers essential fields such as names, ages, and transaction details
#2. Segments customers into categories (VIP, Regular, New) and age groups
#3. Aggregates customer-level metrics:
#-total orders
#-total sales
#-total quantity purchased
#-total products
#-lifespan (in months)
#4. Calculates valuable KPIs:
#- recency (months since last order)
#- average order value
#- average monthly spend
###############################################################################

Create view  datawarehouse_analytics_customers as

with base_query as (
#-------------------------------------------------------------------------------------#
#1) Base Query: Retrives core columns from tables
#-------------------------------------------------------------------------------------#
select 
f.order_number,
f.product_key,
f.order_date,
f.sales_amount,
f.quantity,
c.customer_key,
c.customer_number,
c.first_name,
c.last_name,
concat(c.first_name, '', c.last_name) as customer_name,
timestampdiff(year, c.birthdate, curdate()) age
from fact_sales as f
left join dim_customers as c
on c.customer_key = f.customer_key
where order_date is not null)

, customer_aggregation as (
#--------------------------------------------------------------------------#
#2 Customer aggregations: Summarizes key metrics at the customer level
#--------------------------------------------------------------------------#
select
customer_key,
customer_number,
customer_name,
age,
count(DISTINCT order_number) as total_orders,
sum(sales_amount) as total_sales,
sum(quantity) as total_quantity,
count(distinct product_key) as total_products,
max(order_date) as last_order_date,
timestampdiff(month, min(order_date), max(order_date)) as lifespan
from base_query
group by
	customer_key,
    customer_number,
    customer_name,
    age
)
select
customer_key,
customer_number,
customer_name,
age,
CASE when age < 20 then 'Under 20'
     when age between 20 and 29 then '20-29'
     when age between 30 and 39 then '30-39'
     when age between 40 and 49 then '40-49'
     else '50 and above'
end as age_group,
case
 WHEN lifespan >= 12 AND total_sales > 5000 THEN 'VIP'
 WHEN lifespan >= 12 AND total_sales <= 5000 THEN 'Regular'
 ELSE 'New'
END AS customer_segment,
last_order_date,
Timestampdiff(month, last_order_date, curdate()) as recency,
total_orders,
total_sales,
total_quantity,
total_products
lifespan,
#---------------------------------------------------------------------------------------#
## compuate average order value (AVO)
#----------------------------------------------------------------------------------------#
Case when total_sales = 0 then 0
     else total_sales/ total_orders 
end as avg_order_value,

#Compute average monthly spend

case when lifespan = 0 then total_sales
     else total_sales / lifespan
	end as avg_monthly_spend
from customer_aggregation;
#-------------------------------------------------------------------------------------------#
#DATA CLEANED QUERY
#-------------------------------------------------------------------------------------------#
select *
from datawarehouse_analytics_customers;