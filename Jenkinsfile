// DevSecOps pipeline template — Jenkins (declarative)
// Author: J Siva Jegathesan — Senior AWS DevOps / Cloud Security Engineer
// Portfolio: https://sivasiva1997.github.io | GitHub: https://github.com/sivasiva1997
//
// Security gates, in order:
//   SAST (SonarQube quality gate) -> SCA (Snyk, fail on high+) ->
//   Image scan (Trivy, fail on high/critical fixable) ->
//   DAST (OWASP ZAP baseline vs staging) -> Deploy to ECS Fargate ->
//   Smoke test, with automatic rollback on failure.
//
// No secrets live in this file. Everything sensitive is referenced by
// Jenkins credentials ID. Replace every placeholder marked TODO.

pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        timeout(time: 60, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    parameters {
        string(name: 'AWS_REGION', defaultValue: 'ap-south-1', description: 'AWS region')
        string(name: 'AWS_ACCOUNT_ID', defaultValue: '111122223333', description: 'TODO: replace with your AWS account ID')
        string(name: 'ECR_REPOSITORY', defaultValue: 'my-app', description: 'ECR repository name')
        string(name: 'ECS_CLUSTER', defaultValue: 'my-app-cluster', description: 'ECS cluster name')
        string(name: 'ECS_SERVICE', defaultValue: 'my-app-service', description: 'ECS service name')
        string(name: 'TASK_FAMILY', defaultValue: 'my-app', description: 'ECS task definition family')
        string(name: 'STAGING_URL', defaultValue: 'https://staging.example.com', description: 'TODO: staging URL for DAST')
        booleanParam(name: 'RUN_DAST', defaultValue: true, description: 'Run OWASP ZAP baseline scan')
        booleanParam(name: 'DEPLOY', defaultValue: true, description: 'Deploy to ECS Fargate after gates pass')
    }

    environment {
        IMAGE_TAG = "${env.BUILD_NUMBER}-${env.GIT_COMMIT?.take(7) ?: 'local'}"
        ECR_REGISTRY = "${params.AWS_ACCOUNT_ID}.dkr.ecr.${params.AWS_REGION}.amazonaws.com"
        IMAGE_URI = "${ECR_REGISTRY}/${params.ECR_REPOSITORY}:${IMAGE_TAG}"
        SONAR_PROJECT_KEY = 'my-app' // TODO: your SonarQube project key
        // Credential IDs only — values live in Jenkins > Credentials.
        AWS_CREDENTIALS_ID = 'aws-ecs-deployer'        // TODO: AWS access key / role credential
        SONAR_TOKEN_ID = 'sonarqube-token'             // TODO: SonarQube token (secret text)
        SNYK_TOKEN_ID = 'snyk-token'                   // TODO: Snyk token (secret text)
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
                sh 'git rev-parse --short HEAD'
            }
        }

        stage('Build') {
            steps {
                // TODO: replace with your build command, e.g.
                //   sh 'mvn -B -DskipTests package'
                //   sh 'npm ci && npm run build'
                //   sh './gradlew assemble'
                sh 'echo "TODO: build step — replace with your stack build command"'
            }
        }

        stage('Unit Tests') {
            steps {
                // TODO: replace with your test command, e.g.
                //   sh 'mvn -B test'
                //   sh 'npm test -- --ci'
                //   sh 'pytest -q --cov'
                sh 'echo "TODO: unit tests — replace with your test command"'
            }
            post {
                always {
                    // Publish reports if your stack produces them; keep tolerant.
                    junit allowEmptyResults: true, testResults: '**/test-results/**/*.xml,**/surefire-reports/*.xml'
                }
            }
        }

        stage('SAST — SonarQube') {
            steps {
                withCredentials([string(credentialsId: env.SONAR_TOKEN_ID, variable: 'SONAR_TOKEN')]) {
                    // Requires the SonarQube Scanner plugin + a server named
                    // 'SonarQube' in Manage Jenkins > System, OR use the CLI:
                    //   sonar-scanner -Dsonar.projectKey=$SONAR_PROJECT_KEY \
                    //     -Dsonar.host.url=$SONAR_HOST_URL -Dsonar.token=$SONAR_TOKEN
                    withSonarQubeEnv('SonarQube') {
                        sh '''
                            sonar-scanner \
                              -Dsonar.projectKey="$SONAR_PROJECT_KEY" \
                              -Dsonar.sources=. \
                              -Dsonar.token="$SONAR_TOKEN"
                        '''
                    }
                }
            }
        }

        stage('SAST — Quality Gate') {
            steps {
                timeout(time: 10, unit: 'MINUTES') {
                    // Requires SonarQube webhook -> Jenkins /sonarqube-webhook/
                    waitForQualityGate abortPipeline: true
                }
            }
        }

        stage('SCA — Snyk (fail on high)') {
            steps {
                withCredentials([string(credentialsId: env.SNYK_TOKEN_ID, variable: 'SNYK_TOKEN')]) {
                    // Fails the build on high/critical dependency vulnerabilities.
                    sh 'snyk test --severity-threshold=high --all-projects'
                    sh 'snyk monitor --all-projects || true'
                }
            }
        }

        stage('Docker Build') {
            steps {
                sh 'docker build -t "$IMAGE_URI" .'
            }
        }

        stage('Image Scan — Trivy') {
            steps {
                // Fail on fixable HIGH/CRITICAL findings in the image.
                // Alternative: snyk container test "$IMAGE_URI" --severity-threshold=high
                sh '''
                    trivy image \
                      --severity HIGH,CRITICAL \
                      --ignore-unfixed \
                      --exit-code 1 \
                      --no-progress \
                      "$IMAGE_URI"
                '''
            }
        }

        stage('Push to ECR') {
            steps {
                withCredentials([[
                    $class: 'AmazonWebServicesCredentialsBinding',
                    credentialsId: env.AWS_CREDENTIALS_ID
                ]]) {
                    sh '''
                        aws ecr get-login-password --region "$AWS_REGION" \
                          | docker login --username AWS --password-stdin "$ECR_REGISTRY"
                        # Create the repo if it does not exist yet (idempotent-ish).
                        aws ecr describe-repositories --region "$AWS_REGION" \
                            --repository-names "$ECR_REPOSITORY" >/dev/null 2>&1 \
                          || aws ecr create-repository --region "$AWS_REGION" \
                               --repository-name "$ECR_REPOSITORY" \
                               --image-scanning-configuration scanOnPush=true \
                               --encryption-configuration encryptionType=AES256
                        docker push "$IMAGE_URI"
                    '''
                }
            }
        }

        stage('DAST — OWASP ZAP Baseline') {
            when {
                expression { return params.RUN_DAST }
            }
            steps {
                // Baseline (passive) scan against staging. -I = do not fail
                // on warnings; remove -I / tune rules file to gate harder.
                // TODO: point STAGING_URL at a real staging deployment.
                sh '''
                    docker run --rm -v "$PWD:/zap/wrk:rw" \
                      ghcr.io/zaproxy/zaproxy:stable \
                      zap-baseline.py -t "$STAGING_URL" \
                        -r zap-report.html -J zap-report.json -I
                '''
            }
            post {
                always {
                    archiveArtifacts artifacts: 'zap-report.*', allowEmptyArchive: true
                }
            }
        }

        stage('Deploy to ECS Fargate') {
            when {
                expression { return params.DEPLOY }
            }
            steps {
                withCredentials([[
                    $class: 'AmazonWebServicesCredentialsBinding',
                    credentialsId: env.AWS_CREDENTIALS_ID
                ]]) {
                    script {
                        // Remember the currently running revision so rollback
                        // can return to exactly this version.
                        env.PREVIOUS_TASK_DEF = sh(
                            script: '''
                                aws ecs describe-services --region "$AWS_REGION" \
                                  --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
                                  --query 'services[0].taskDefinition' --output text
                            ''',
                            returnStdout: true
                        ).trim()
                        echo "Previous task definition: ${env.PREVIOUS_TASK_DEF}"
                    }
                    sh '''
                        # Render a new revision from ecs/task-definition.json,
                        # substituting the freshly pushed image.
                        jq --arg IMAGE "$IMAGE_URI" \
                           '.containerDefinitions[0].image = $IMAGE' \
                           ecs/task-definition.json > /tmp/task-def.json

                        NEW_TASK_DEF=$(aws ecs register-task-definition \
                          --region "$AWS_REGION" \
                          --cli-input-json file:///tmp/task-def.json \
                          --query 'taskDefinition.taskDefinitionArn' --output text)
                        echo "Registered: $NEW_TASK_DEF"
                        echo "$NEW_TASK_DEF" > .new-task-def-arn

                        aws ecs update-service --region "$AWS_REGION" \
                          --cluster "$ECS_CLUSTER" --service "$ECS_SERVICE" \
                          --task-definition "$NEW_TASK_DEF" \
                          --force-new-deployment >/dev/null

                        echo "Waiting for service to stabilise..."
                        aws ecs wait services-stable --region "$AWS_REGION" \
                          --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE"
                    '''
                }
            }
        }

        stage('Smoke Test') {
            when {
                expression { return params.DEPLOY }
            }
            steps {
                // TODO: point at the service's health endpoint (ALB DNS).
                sh '''
                    for i in 1 2 3 4 5; do
                      if curl -fsS --max-time 10 "$STAGING_URL/health"; then
                        echo "Smoke test passed"
                        exit 0
                      fi
                      echo "Attempt $i failed, retrying in 10s..."
                      sleep 10
                    done
                    echo "Smoke test FAILED"
                    exit 1
                '''
            }
        }
    }

    post {
        failure {
            script {
                // Automatic rollback: only if we actually started a deploy
                // and captured the previous revision.
                if (params.DEPLOY && env.PREVIOUS_TASK_DEF) {
                    echo "Build failed after deploy started — rolling back to ${env.PREVIOUS_TASK_DEF}"
                    withCredentials([[
                        $class: 'AmazonWebServicesCredentialsBinding',
                        credentialsId: env.AWS_CREDENTIALS_ID
                    ]]) {
                        sh """
                            chmod +x scripts/rollback.sh
                            ./scripts/rollback.sh \\
                              --region "${params.AWS_REGION}" \\
                              --cluster "${params.ECS_CLUSTER}" \\
                              --service "${params.ECS_SERVICE}" \\
                              --task-definition "${env.PREVIOUS_TASK_DEF}"
                        """
                    }
                } else {
                    echo 'Build failed before deploy — no rollback needed.'
                }
            }
        }
        always {
            sh 'docker rmi "$IMAGE_URI" || true'
            cleanWs()
        }
    }
}
