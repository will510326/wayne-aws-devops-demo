provider "aws" {
  region = "ap-northeast-1"
}

# === 1. 建立 ECR 倉庫 (存放映像檔) ===
# 因為 Week 2 的被刪了，我們這裡重新建一個
resource "aws_ecr_repository" "my_app_repo" {
  name                 = "wayne-repo"
  image_tag_mutability = "MUTABLE"
  force_delete         = true # 方便練習完後刪除

  image_scanning_configuration {
    scan_on_push = true
  }
}

# === 2. 建立 ECS Cluster (容器的家) ===
resource "aws_ecs_cluster" "my_cluster" {
  name = "wayne-ecs-cluster"
}

# === 3. 建立 IAM Role (ECS 的身份證) ===
# 讓 Fargate 有權限去拉取 Image 和寫 Log

# 3.1 定義角色：誰可以扮演？ (ECS 服務)
resource "aws_iam_role" "ecs_task_execution_role" {
  name = "wayne-ecs-execution-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

# 3.2 賦予權限：它可以做什麼？ (拉 Image、寫 Log)
resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_policy" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# === Output (輸出重要資訊) ===
output "ecr_repository_url" {
  value = aws_ecr_repository.my_app_repo.repository_url
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.my_cluster.name
}

output "ecs_task_execution_role_arn" {
  value = aws_iam_role.ecs_task_execution_role.arn
}

# ==========================================
# Day 2 新增內容：網路與任務定義
# ==========================================

# --- 1. 準備網路環境 (直接使用 AWS 預設的 VPC) ---
# 我們不自建 VPC，直接查出帳號裡原本就有的 Default VPC
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# --- 2. 建立防火牆 (Security Group) ---
# 允許外部存取 8000 Port
resource "aws_security_group" "ecs_sg" {
  name        = "wayne-ecs-sg"
  description = "Allow port 8000 for ECS"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 8000
    to_port     = 8000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- 3. 定義任務 (Task Definition) ---
# 這就是 ECS 的 "docker-compose.yml"
resource "aws_ecs_task_definition" "my_app_task" {
  family                   = "wayne-app-task" # 任務家族名稱
  network_mode             = "awsvpc"         # Fargate 模式強制使用 awsvpc
  requires_compatibilities = ["FARGATE"]
  cpu                      = 256              # 0.25 vCPU (最小規格)
  memory                   = 512              # 0.5 GB 記憶體

  # 指定執行角色的 ARN (昨天建立的，這裡引用它)
  execution_role_arn = aws_iam_role.ecs_task_execution_role.arn

  # 容器定義 (這裡就是重頭戲！)
  # 我們在一個 Task 裡塞兩個容器：App + Redis
  container_definitions = jsonencode([
    {
      name      = "wayne-app"
      image     = "${aws_ecr_repository.my_app_repo.repository_url}:v1"
      essential = true
      portMappings = [
        {
          containerPort = 8000
          hostPort      = 8000
        }
      ]
      # 因為 Redis 跟我在同一個家 (Task)，所以我連 localhost 就找得到它
      environment = [
        { name = "REDIS_HOST", value = "localhost" }
      ]
      # 設定 Log 讓我們可以在 CloudWatch 看到 print 的內容
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = "/ecs/wayne-app"
          "awslogs-region"        = "ap-northeast-1"
          "awslogs-stream-prefix" = "ecs"
          "awslogs-create-group"  = "true"
        }
      }
    },
    {
      name      = "redis"
      image     = "public.ecr.aws/docker/library/redis:alpine"
      essential = true
      # Redis 不需要對外開 Port，只有內網 (localhost) 用得到
    }
  ])
}

# --- Output ---
output "task_definition_arn" {
  value = aws_ecs_task_definition.my_app_task.arn
}

# ==========================================
# Day 2 補丁：手動建立 Log Group
# ==========================================
# 既然 ECS 沒權限建，那我們就用 Terraform 先建好給它用
resource "aws_cloudwatch_log_group" "ecs_log_group" {
  name              = "/ecs/wayne-app"
  retention_in_days = 7 # Log 只保留 7 天，省錢的好習慣
}

# ==========================================
# Day 4 新增內容：Load Balancer (ALB)
# ==========================================

# --- 1. 建立 ALB 的防火牆 ---
# 這是給 "櫃台" 用的，允許全世界 (0.0.0.0/0) 連接它的 80 Port
resource "aws_security_group" "alb_sg" {
  name        = "wayne-alb-sg"
  description = "Allow HTTP traffic to ALB"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- 2. 建立 ALB 本體 ---
resource "aws_lb" "my_alb" {
  name               = "wayne-app-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_sg.id]
  subnets            = data.aws_subnets.default.ids
}

# --- 3. 建立 Target Group (目標群組) ---
# 這是 ALB 的 "轉接名單"，Fargate 會自動把自己註冊進來
resource "aws_lb_target_group" "my_tg" {
  name        = "wayne-app-tg"
  port        = 8000            # 注意：這裡要對應容器的 Port (8000)
  protocol    = "HTTP"
  vpc_id      = data.aws_vpc.default.id
  target_type = "ip"            # Fargate 模式必須設為 "ip"

  # 健康檢查：ALB 會定期問容器 "你還活著嗎？"
  health_check {
    path                = "/"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

# --- 4. 建立 Listener (監聽器) ---
# 設定規則：收到 HTTP:80 的流量，就轉發給上面的 Target Group
resource "aws_lb_listener" "my_listener" {
  load_balancer_arn = aws_lb.my_alb.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.my_tg.arn
  }
}

# --- Output: ALB 的網址 ---
output "alb_dns_name" {
  value = aws_lb.my_alb.dns_name
}

# ==========================================
# Day 3 & 4 核心內容：ECS Service (自動管家)
# ==========================================

resource "aws_ecs_service" "my_app_service" {
  name            = "wayne-app-service"           # 服務名稱 (GitHub Actions 就是找這個！)
  cluster         = aws_ecs_cluster.my_cluster.id # 住在哪個社區？
  task_definition = aws_ecs_task_definition.my_app_task.arn # 用哪份食譜？
  desired_count   = 1                             # 要維持幾個分身？
  launch_type     = "FARGATE"

  # 網路設定
  network_configuration {
    subnets          = data.aws_subnets.default.ids
    security_groups  = [aws_security_group.ecs_sg.id]
    assign_public_ip = true
  }

  # === 連接 Load Balancer ===
  load_balancer {
    target_group_arn = aws_lb_target_group.my_tg.arn
    container_name   = "wayne-app" # 對應 Task Definition 裡的容器名稱
    container_port   = 8000
  }

  # === 依賴關係 ===
  # 確保 ALB 監聽器建好後，才建立 Service，不然會報錯
  depends_on = [aws_lb_listener.my_listener]

  lifecycle {
    ignore_changes = [desired_count]
  }
}

# ==========================================
# Day 5 新增內容：Auto Scaling (自動擴展)
# ==========================================

# --- 1. 定義擴展目標 (設定上下限) ---
resource "aws_appautoscaling_target" "ecs_target" {
  max_capacity       = 5
  min_capacity       = 1
  resource_id        = "service/${aws_ecs_cluster.my_cluster.name}/${aws_ecs_service.my_app_service.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

# --- 2. 定義擴展策略 (設定觸發條件) ---
resource "aws_appautoscaling_policy" "ecs_policy_cpu" {
  name               = "cpu-auto-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.ecs_target.resource_id
  scalable_dimension = aws_appautoscaling_target.ecs_target.scalable_dimension
  service_namespace  = aws_appautoscaling_target.ecs_target.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value = 50.0
  }
}