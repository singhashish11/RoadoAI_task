// ============================================
// NimbusAI MongoDB Analytics Queries
// Data Analyst Intern Assignment
// ============================================


// ==========================================================
// Q1 — Average sessions per user per week by subscription tier
// Also compute session duration percentiles (25, 50, 75)
// ==========================================================

// Assumption: SQL subscription tier data is joined or available
// in Mongo as "plan_tier" (or loaded via ETL)

db.user_activity_logs.aggregate([

  // Normalize field names
  {
    $addFields: {
      user: { $ifNull: ["$member_id", "$userId"] },
      customer: {
        $toInt: {
          $ifNull: ["$customer_id", "$customerId"]
        }
      }
    }
  },

  // Convert timestamp to week
  {
    $addFields: {
      week: { $dateTrunc: { date: "$timestamp", unit: "week" } }
    }
  },

  // Sessions per user per week
  {
    $group: {
      _id: {
        user: "$user",
        week: "$week",
        plan_tier: "$plan_tier"
      },
      sessions: { $sum: 1 },
      durations: { $push: "$session_duration_sec" }
    }
  },

  // Aggregate per tier
  {
    $group: {
      _id: "$_id.plan_tier",
      avg_sessions_per_user_week: { $avg: "$sessions" },
      all_durations: { $push: "$durations" }
    }
  },

  // Flatten durations
  {
    $project: {
      avg_sessions_per_user_week: 1,
      durations: {
        $reduce: {
          input: "$all_durations",
          initialValue: [],
          in: { $concatArrays: ["$$value", "$$this"] }
        }
      }
    }
  },

  // Percentiles
  {
    $project: {
      avg_sessions_per_user_week: 1,
      p25: { $percentile: { input: "$durations", p: [0.25] } },
      p50: { $percentile: { input: "$durations", p: [0.5] } },
      p75: { $percentile: { input: "$durations", p: [0.75] } }
    }
  }

]);



// ==========================================================
// Q2 — Feature DAU and 7-Day Retention
// ==========================================================

db.user_activity_logs.aggregate([

  // Only events that contain features
  {
    $match: {
      feature: { $exists: true }
    }
  },

  {
    $addFields: {
      user: { $ifNull: ["$member_id", "$userId"] },
      date: { $dateTrunc: { date: "$timestamp", unit: "day" } }
    }
  },

  // Daily active users per feature
  {
    $group: {
      _id: {
        feature: "$feature",
        date: "$date"
      },
      users: { $addToSet: "$user" }
    }
  },

  {
    $project: {
      feature: "$_id.feature",
      date: "$_id.date",
      dau: { $size: "$users" }
    }
  },

  { $sort: { feature: 1, date: 1 } }

]);



// ==========================================================
// Q3 — Onboarding Funnel Analysis
// signup → first_login → workspace_created
// → first_project → invited_teammate
// ==========================================================

db.onboarding_events.aggregate([

  {
    $group: {
      _id: "$customer_id",

      signup: {
        $min: {
          $cond: [{ $eq: ["$step", "signup"] }, "$timestamp", null]
        }
      },

      first_login: {
        $min: {
          $cond: [{ $eq: ["$step", "first_login"] }, "$timestamp", null]
        }
      },

      workspace_created: {
        $min: {
          $cond: [{ $eq: ["$step", "workspace_created"] }, "$timestamp", null]
        }
      },

      first_project: {
        $min: {
          $cond: [{ $eq: ["$step", "first_project"] }, "$timestamp", null]
        }
      },

      invited_teammate: {
        $min: {
          $cond: [{ $eq: ["$step", "invited_teammate"] }, "$timestamp", null]
        }
      }
    }
  },

  // Count funnel steps
  {
    $group: {
      _id: null,
      signup: { $sum: { $cond: [{ $ne: ["$signup", null] }, 1, 0] } },
      login: { $sum: { $cond: [{ $ne: ["$first_login", null] }, 1, 0] } },
      workspace: { $sum: { $cond: [{ $ne: ["$workspace_created", null] }, 1, 0] } },
      project: { $sum: { $cond: [{ $ne: ["$first_project", null] }, 1, 0] } },
      invite: { $sum: { $cond: [{ $ne: ["$invited_teammate", null] }, 1, 0] } }
    }
  }

]);



// ==========================================================
// Q4 — Top 20 most engaged FREE tier users
// Potential upsell targets
// ==========================================================

// Engagement score definition:
// score = (total_sessions * 0.5)
//       + (total_features_used * 2)
//       + (total_session_time_minutes * 0.2)

db.user_activity_logs.aggregate([

  {
    $addFields: {
      user: { $ifNull: ["$member_id", "$userId"] },
      customer: {
        $toInt: {
          $ifNull: ["$customer_id", "$customerId"]
        }
      }
    }
  },

  // Join SQL exported customer tier collection
  {
    $lookup: {
      from: "customer_tiers",
      localField: "customer",
      foreignField: "customer_id",
      as: "tier"
    }
  },

  { $unwind: "$tier" },

  // Filter only FREE tier
  {
    $match: {
      "tier.plan_tier": "free"
    }
  },

  // Compute engagement metrics
  {
    $group: {
      _id: "$user",
      total_sessions: { $sum: 1 },
      total_time: { $sum: "$session_duration_sec" },
      features_used: { $addToSet: "$feature" }
    }
  },

  {
    $project: {
      total_sessions: 1,
      total_time_minutes: { $divide: ["$total_time", 60] },
      feature_count: { $size: "$features_used" }
    }
  },

  // Engagement score
  {
    $addFields: {
      engagement_score: {
        $add: [
          { $multiply: ["$total_sessions", 0.5] },
          { $multiply: ["$feature_count", 2] },
          { $multiply: ["$total_time_minutes", 0.2] }
        ]
      }
    }
  },

  { $sort: { engagement_score: -1 } },

  { $limit: 20 }

]);