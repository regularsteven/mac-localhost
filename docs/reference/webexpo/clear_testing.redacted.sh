#!/bin/bash

# Exit immediately if a command fails
set -e

echo "🧼 Clearing test users and orders with '@*****.example'..."

# Step 1: Delete test users
echo "👤 Deleting users..."
wp user list --fields=ID,user_email --format=csv | grep '@*****.example$' | cut -d',' -f1 | while read -r user_id; do
  echo "  Deleting user ID: $user_id"
  wp user delete "$user_id" --yes
done

# Step 2: Identify table prefix dynamically from wp-config.php
prefix=$(grep table_prefix $HOME/Sites/webexpo/public/wp-config.php | cut -d"'" -f2)

# Step 3: Delete test orders
echo "🛒 Deleting orders..."
wp db query "SELECT post_id FROM ${prefix}postmeta WHERE meta_key = '_billing_email' AND meta_value LIKE '%@*****.example'" --skip-column-names | while read -r order_id; do
  echo "  Deleting order ID: $order_id"
  wp post delete "$order_id" --force
done

echo "✅ Done. Test users and orders cleared."
