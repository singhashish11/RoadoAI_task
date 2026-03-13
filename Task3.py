# ==========================================================
# NimbusAI Data Analysis Script
# Data Analyst Intern Take-Home Challenge
# ==========================================================

# Libraries
import pandas as pd
import numpy as np
from pymongo import MongoClient
import psycopg2
from scipy import stats
from datetime import datetime



# ==========================================================
# 1. CONNECT TO DATABASES
# ==========================================================

# PostgreSQL connection
pg_conn = psycopg2.connect(
    host="localhost",
    database="nimbus",
    user="postgres",
    password="password"
)

# MongoDB connection
mongo_client = MongoClient("mongodb://localhost:27017/")
mongo_db = mongo_client["nimbus_events"]



# ==========================================================
# 2. LOAD SQL DATA
# ==========================================================

customers = pd.read_sql("SELECT * FROM customers", pg_conn)
subscriptions = pd.read_sql("SELECT * FROM subscriptions", pg_conn)
plans = pd.read_sql("SELECT * FROM plans", pg_conn)
tickets = pd.read_sql("SELECT * FROM support_tickets", pg_conn)

print("SQL Data Loaded")
print("Customers:", customers.shape)



# ==========================================================
# 3. LOAD MONGODB DATA
# ==========================================================

activity = pd.DataFrame(list(mongo_db.user_activity_logs.find()))
nps = pd.DataFrame(list(mongo_db.nps_survey_responses.find()))
onboarding = pd.DataFrame(list(mongo_db.onboarding_events.find()))

print("MongoDB Data Loaded")
print("Activity rows:", activity.shape)



# ==========================================================
# 4. DATA CLEANING
# ==========================================================

print("Before cleaning:", activity.shape)


# ---- Normalize customer_id field names ----

activity["customer_id"] = activity["customer_id"].fillna(activity.get("customerId"))

activity["customer_id"] = pd.to_numeric(activity["customer_id"], errors="coerce")


# ---- Handle missing values ----

activity["session_duration_sec"] = activity["session_duration_sec"].fillna(0)


# ---- Convert timestamps ----

activity["timestamp"] = pd.to_datetime(activity["timestamp"], errors="coerce")


# ---- Remove duplicates ----

activity = activity.drop_duplicates()


# ---- Trim whitespace issues in SQL ----

customers["company_name"] = customers["company_name"].str.strip()


# ---- Handle empty company names ----

customers = customers[customers["company_name"] != ""]


print("After cleaning:", activity.shape)



# ==========================================================
# 5. MERGE SQL + MONGODB DATA
# ==========================================================

# Merge subscription tier
customer_plan = subscriptions.merge(plans, on="plan_id")

merged = activity.merge(
    customer_plan[["customer_id", "plan_tier"]],
    on="customer_id",
    how="left"
)

print("Merged dataset size:", merged.shape)



# ==========================================================
# 6. FEATURE USAGE METRICS
# ==========================================================

feature_usage = merged.groupby("feature").agg(
    users=("customer_id", "nunique"),
    sessions=("customer_id", "count"),
    avg_session_time=("session_duration_sec", "mean")
).reset_index()

print(feature_usage.head())



# ==========================================================
# 7. HYPOTHESIS TEST
# ==========================================================

"""
Hypothesis:
Customers who use 'gantt_charts' feature churn less.

H0: Feature usage has no effect on churn
H1: Customers using feature have lower churn rate
Significance level = 0.05
Test: Two-proportion z-test
"""

# Customers who used feature
feature_users = merged[merged["feature"] == "gantt_charts"]["customer_id"].unique()

customers["used_feature"] = customers["customer_id"].isin(feature_users)

# Define churn
customers["churned"] = customers["churned_at"].notna()

group1 = customers[customers["used_feature"] == True]["churned"]
group2 = customers[customers["used_feature"] == False]["churned"]

# Convert to numeric
g1 = group1.astype(int)
g2 = group2.astype(int)

# Two sample t-test approximation
stat, p_value = stats.ttest_ind(g1, g2)

print("Hypothesis Test Results")
print("p-value:", p_value)

if p_value < 0.05:
    print("Reject H0: Feature usage significantly affects churn")
else:
    print("Fail to reject H0")



# ==========================================================
# 8. CUSTOMER SEGMENTATION
# ==========================================================

# Engagement metrics
engagement = merged.groupby("customer_id").agg(
    sessions=("customer_id", "count"),
    total_time=("session_duration_sec", "sum"),
    features_used=("feature", "nunique")
).reset_index()


# Engagement score
engagement["engagement_score"] = (
    engagement["sessions"] * 0.4 +
    engagement["features_used"] * 2 +
    engagement["total_time"] / 600
)


# Segment customers
def segment(score):

    if score > 100:
        return "Power Users"
    elif score > 50:
        return "Active Users"
    elif score > 20:
        return "Casual Users"
    else:
        return "Low Engagement"

engagement["segment"] = engagement["engagement_score"].apply(segment)

print(engagement["segment"].value_counts())



# ==========================================================
# 9. SAVE RESULTS
# ==========================================================

feature_usage.to_csv("feature_usage_summary.csv", index=False)
engagement.to_csv("customer_segments.csv", index=False)

print("Analysis complete. Results exported.")