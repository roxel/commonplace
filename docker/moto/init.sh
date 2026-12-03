set -eu

dlq_url=$(aws sqs create-queue --queue-name commonplace-fetch-dlq --query QueueUrl --output text)
dlq_arn=$(aws sqs get-queue-attributes --queue-url "$dlq_url" --attribute-names QueueArn --query Attributes.QueueArn --output text)
aws sqs create-queue --queue-name commonplace-fetch \
  --attributes "{\"RedrivePolicy\": \"{\\\"deadLetterTargetArn\\\":\\\"$dlq_arn\\\",\\\"maxReceiveCount\\\":\\\"3\\\"}\"}"
aws s3api create-bucket --bucket commonplace-local --create-bucket-configuration LocationConstraint=eu-central-1

touch /tmp/ready
sleep infinity
