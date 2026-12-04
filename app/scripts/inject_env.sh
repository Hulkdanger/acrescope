#!/bin/bash
# Script to inject environment variables into web/index.html before Flutter build
# This ensures the Google Maps API key is loaded from .env and not hardcoded

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$PROJECT_ROOT/.env"
INDEX_HTML="$PROJECT_ROOT/web/index.html"

# Check if .env file exists
if [ ! -f "$ENV_FILE" ]; then
  echo "Error: .env file not found at $ENV_FILE"
  echo "Please create .env file with GOOGLE_MAPS_API_KEY=your_key"
  exit 1
fi

# Load GOOGLE_MAPS_API_KEY from .env file
GOOGLE_MAPS_API_KEY=$(grep "^GOOGLE_MAPS_API_KEY=" "$ENV_FILE" | cut -d '=' -f2- | sed 's/^["'\'']//;s/["'\'']$//')

# Check if GOOGLE_MAPS_API_KEY is set
if [ -z "$GOOGLE_MAPS_API_KEY" ]; then
  echo "Error: GOOGLE_MAPS_API_KEY not found in .env file"
  echo "Please ensure .env contains: GOOGLE_MAPS_API_KEY=your_key"
  exit 1
fi

# Create a temporary file with the replaced content
TEMP_FILE=$(mktemp)
sed "s|{{GOOGLE_MAPS_API_KEY}}|$GOOGLE_MAPS_API_KEY|g" "$INDEX_HTML" > "$TEMP_FILE"

# Replace the original file
mv "$TEMP_FILE" "$INDEX_HTML"

echo "✓ Injected Google Maps API key into web/index.html"
