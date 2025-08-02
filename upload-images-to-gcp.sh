#!/bin/bash

#
# This file is part of Cisco Modeling Labs
# Copyright (c) 2019-2025, Cisco Systems, Inc.
# All rights reserved.
#

set -e

# Configuration
PROJECT_ID=""
BUCKET_NAME=""
REGION="us-central1"
IMAGES_DIR="./images"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_usage() {
    echo "Usage: $0 -p PROJECT_ID -b BUCKET_NAME [-r REGION] [-d IMAGES_DIR]"
    echo ""
    echo "Options:"
    echo "  -p PROJECT_ID    GCP Project ID"
    echo "  -b BUCKET_NAME   GCS bucket name for storing images"
    echo "  -r REGION        GCP region (default: us-central1)"
    echo "  -d IMAGES_DIR    Directory containing images (default: ./images)"
    echo "  -h               Show this help message"
    echo ""
    echo "Environment variables:"
    echo "  GOOGLE_APPLICATION_CREDENTIALS - Path to service account key file"
    echo ""
    echo "Example:"
    echo "  $0 -p my-gcp-project -b my-cml-images-bucket"
}

# Parse command line arguments
while getopts "p:b:r:d:h" opt; do
    case $opt in
        p)
            PROJECT_ID="$OPTARG"
            ;;
        b)
            BUCKET_NAME="$OPTARG"
            ;;
        r)
            REGION="$OPTARG"
            ;;
        d)
            IMAGES_DIR="$OPTARG"
            ;;
        h)
            print_usage
            exit 0
            ;;
        \?)
            echo "Invalid option: -$OPTARG" >&2
            print_usage
            exit 1
            ;;
    esac
done

# Validate required parameters
if [[ -z "$PROJECT_ID" || -z "$BUCKET_NAME" ]]; then
    echo -e "${RED}Error: PROJECT_ID and BUCKET_NAME are required${NC}"
    print_usage
    exit 1
fi

# Check if gcloud is installed
if ! command -v gcloud &> /dev/null; then
    echo -e "${RED}Error: gcloud CLI is not installed${NC}"
    echo "Please install Google Cloud SDK: https://cloud.google.com/sdk/docs/install"
    exit 1
fi

# Check if gsutil is available
if ! command -v gsutil &> /dev/null; then
    echo -e "${RED}Error: gsutil is not available${NC}"
    echo "Please ensure Google Cloud SDK is properly installed"
    exit 1
fi

# Authenticate and set project
echo -e "${YELLOW}Setting up GCP project: $PROJECT_ID${NC}"
gcloud config set project "$PROJECT_ID"

# Check if authenticated
if ! gcloud auth application-default print-access-token &> /dev/null; then
    echo -e "${YELLOW}Authenticating with Google Cloud...${NC}"
    gcloud auth application-default login
fi

# Create bucket if it doesn't exist
echo -e "${YELLOW}Checking if bucket exists: gs://$BUCKET_NAME${NC}"
if ! gsutil ls -b "gs://$BUCKET_NAME" &> /dev/null; then
    echo -e "${YELLOW}Creating bucket: gs://$BUCKET_NAME${NC}"
    gsutil mb -p "$PROJECT_ID" -c STANDARD -l "$REGION" "gs://$BUCKET_NAME"
    
    # Enable versioning
    gsutil versioning set on "gs://$BUCKET_NAME"
    echo -e "${GREEN}Bucket created successfully${NC}"
else
    echo -e "${GREEN}Bucket already exists${NC}"
fi

# Check if images directory exists
if [[ ! -d "$IMAGES_DIR" ]]; then
    echo -e "${RED}Error: Images directory not found: $IMAGES_DIR${NC}"
    exit 1
fi

# Function to upload a single image
upload_image() {
    local image_file="$1"
    local filename=$(basename "$image_file")
    
    echo -e "${YELLOW}Uploading $filename...${NC}"
    
    # Upload with metadata
    gsutil -m cp "$image_file" "gs://$BUCKET_NAME/"
    
    if [[ $? -eq 0 ]]; then
        echo -e "${GREEN}✓ Successfully uploaded $filename${NC}"
        
        # Set object metadata
        gsutil setmeta -h "Cache-Control:no-cache" "gs://$BUCKET_NAME/$filename"
        
        return 0
    else
        echo -e "${RED}✗ Failed to upload $filename${NC}"
        return 1
    fi
}

# Find and upload all image files
echo -e "${YELLOW}Scanning for images in $IMAGES_DIR...${NC}"

# Common image extensions
IMAGE_EXTENSIONS=("*.qcow2" "*.vmdk" "*.vdi" "*.img" "*.iso" "*.ova" "*.ovf")

uploaded_count=0
failed_count=0

for ext in "${IMAGE_EXTENSIONS[@]}"; do
    for image_file in "$IMAGES_DIR"/$ext; do
        if [[ -f "$image_file" ]]; then
            if upload_image "$image_file"; then
                ((uploaded_count++))
            else
                ((failed_count++))
            fi
        fi
    done
done

# Upload any compressed archives that might contain images
for archive in "$IMAGES_DIR"/*.{tar.gz,tar.bz2,tar.xz,zip}; do
    if [[ -f "$archive" ]]; then
        if upload_image "$archive"; then
            ((uploaded_count++))
        else
            ((failed_count++))
        fi
    fi
done

# Summary
echo ""
echo -e "${YELLOW}Upload Summary:${NC}"
echo -e "${GREEN}Successfully uploaded: $uploaded_count files${NC}"
if [[ $failed_count -gt 0 ]]; then
    echo -e "${RED}Failed uploads: $failed_count files${NC}"
fi

# List uploaded files
echo ""
echo -e "${YELLOW}Files in bucket gs://$BUCKET_NAME:${NC}"
gsutil ls -l "gs://$BUCKET_NAME/"

echo ""
echo -e "${GREEN}Image upload process completed!${NC}"
echo ""
echo "To use these images in your CML deployment:"
echo "1. Update your config.yml file:"
echo "   gcp:"
echo "     bucket: $BUCKET_NAME"
echo "2. Ensure your GCP service account has access to the bucket"
echo "3. Run terraform apply with target: gcp"

if [[ $failed_count -gt 0 ]]; then
    exit 1
fi