# Apollo 2.4.0 达梦 DM8 适配版部署与使用指南

本分支（`2.4.0-dm`）基于官方 [Apollo v2.4.0](https://github.com/apolloconfig/apollo/releases/tag/v2.4.0)（Spring Boot `2.7.11` / JDK 8）完整适配国产**达梦数据库（DM8）**，支持**单节点快速部署**与**多节点高可用集群部署**，且对现有 Apollo `1.x` / `2.x` 客户端完全向后兼容。

---

## 目录

- [一、达梦适配改造亮点](#一达梦适配改造亮点)
- [二、环境要求](#二环境要求)
- [三、源码构建与出包](#三源码构建与出包)
- [四、达梦数据库初始化](#四达梦数据库初始化)
- [五、单节点部署](#五单节点部署)
- [六、多节点高可用集群部署](#六多节点高可用集群部署)
- [七、业务客户端接入与切集群](#七业务客户端接入与切集群)
- [八、常见问题排查（FAQ）](#八常见问题排查faq)

---

## 一、达梦适配改造亮点

相较于官方 MySQL 版 `v2.4.0`，本分支完成了以下核心达梦适配与稳定性修复：

| 模块 | 改造内容 |
| :--- | :--- |
| **JDBC 驱动与 Profile** | 通过标准 Maven 依赖引入 `com.dameng:DmJdbcDriver18:8.1.3.140`（自动打入可执行 jar，无需外挂驱动）；新增 `application-dm.properties` / `application-dm.yml` 并将 `spring.profiles.group.github` 切换为 `dm`（避免加载 MySQL 专属 `SET NAMES utf8mb4`） |
| **Hibernate 方言** | 新增 `DamengDialect`、`DamengIdentityColumnSupport`、`DamengGetGeneratedKeysDelegate`，解决 DM8 `IDENTITY` 自增列禁止显式传 `DEFAULT` 及 `getGeneratedKeys()` 列名大小写问题 |
| **JPA 与 SQL 兼容** | 1. 全部 23 个实体 `@Where` 与 22 个 `@SQLDelete` 统一双引号化，并为 `apollo-audit` 两张审计表实体补齐列引号，完整兼容大小写敏感模式<br>2. 14 个 Repository 批量软删除改为 `deletedAt = -id`（移除 MySQL 专属 `UNIX_TIMESTAMP(NOW(4))`）<br>3. `InstanceConfigRepository` 原生反引号 SQL 改为数据库无关 JPQL<br>4. 修复 `ItemRepository.countByNamespaceIdAndFilterKeyEmpty` 的 `key <> ''` 改为 `key is not null and length(key) > 0` |
| **Spring Security 认证** | 复用 `2.4.0` 基于 `dialect.openQuote()` 动态引号机制，配合 `DamengDialect` 原生输出双引号认证 SQL（`spring.profiles.active=auth,dm`） |
| **达梦空字符串兼容** | 1. `InstanceConfigAuditUtil` 空 `dataCenter` 自动兜底 `"default"`，解决客户端未配 `idc` 时实例列表为 0 的问题<br>2. `Item` 表放开 `Key/Value` 可空并在读取时 `null → ""`，完整支持空值配置与文本模式多行注释/空行<br>3. `AppNamespace.Comment` 放开可空；`BaseEntity` 兜底 `dataChangeCreatedBy` |
| **建库脚本与连接池** | 提供 `scripts/sql/dm/` 达梦 DM8 建库脚本（ConfigDB 19 表、PortalDB 18 表，含 2.4.0 新增 `AuditLog`/`AuditLogDataInfluence` 与 JDBC Session）；内置 HikariCP 达梦探活与保活配置，消除 `Set network timeout error` 日志刷屏 |

---

## 二、环境要求

| 组件 | 要求 |
| :--- | :--- |
| **JDK** | JDK 1.8+（构建与运行均推荐 JDK 8） |
| **Maven** | Maven 3.6+（仅源码构建需要） |
| **数据库** | 达梦 DM8（支持大小写敏感与不敏感模式；建库时请保持 Schema 名与 JDBC URL 中 `?SCHEMA=...` 一致） |
| **默认端口** | ConfigService `8080`、AdminService `8090`、Portal `8070`（均可在配置文件中按需调整） |

---

## 三、源码构建与出包

项目内置了一键构建与打包脚本，执行后自动完成三服务编译并组装可直接部署的发布包：

```bash
git clone -b 2.4.0-dm git@github.com:hillobro/apollo-dm.git
cd apollo-dm

# 如本机存在多个 JDK，建议指定 JDK 8
export JAVA_HOME=/path/to/jdk1.8

./scripts/dm/build-dm.sh
```

构建完成后产出位于 `dist/` 目录（不纳入 Git 版本控制）：

```text
dist/
├── apollo-dm-2.4.0.tar.gz                   # 完整发布压缩包（直接上传目标服务器解压即用）
└── apollo-dm-2.4.0/
    ├── README.md                            # 本文档
    ├── sql/
    │   ├── apolloconfigdb.sql               # ConfigDB 建库脚本（19 张表）
    │   └── apolloportaldb.sql               # PortalDB 建库脚本（18 张表）
    ├── configservice/
    │   ├── apollo-configservice-2.4.0.jar
    │   └── config/application.properties
    ├── adminservice/
    │   ├── apollo-adminservice-2.4.0.jar
    │   └── config/application.properties
    ├── portal/
    │   ├── apollo-portal-2.4.0.jar
    │   └── config/
    │       ├── application.properties
    │       └── apollo-env.properties
    └── scripts/
        ├── start.sh                         # 支持单机全启 & 集群按角色启动
        └── stop.sh                          # 支持单机全停 & 集群按角色停止
```

---

## 四、达梦数据库初始化

### 1. 创建 Schema 与数据库账号

在达梦 DM8 中创建两个 Schema，并授予应用数据库账号（示例 `APOLLO`）对应 Schema 的读写权限：
- `ApolloConfigDB`（供 `configservice` 与 `adminservice` 使用）
- `ApolloPortalDB`（供 `portal` 使用）

> **大小写说明**：Apollo 启用了 `globally_quoted_identifiers=true`，表名与列名均带双引号。若达梦实例为大小写敏感模式，请确保 Schema 名称与 JDBC URL 中的 `?SCHEMA=ApolloConfigDB`、`?SCHEMA=ApolloPortalDB` 完全一致。

### 2. 执行建库脚本

使用达梦管理工具或 `disql` 依次执行：
1. `sql/apolloconfigdb.sql`（创建 19 张表及初始 `ServerConfig`）
2. `sql/apolloportaldb.sql`（创建 18 张表、初始 `ServerConfig` 及默认管理员账号 `apollo / admin`）

### 3. 配置 `eureka.service.url`（重要）

Apollo 启动时会从 `ApolloConfigDB."ServerConfig"` 读取 `eureka.service.url` 并**覆盖本地配置**。建库完成后请务必按实际部署地址更新该记录：

```sql
-- 单节点示例（替换为实际 IP 和 configservice 端口）
UPDATE "ApolloConfigDB"."ServerConfig"
SET "Value" = 'http://10.0.0.11:8080/eureka/'
WHERE "Key" = 'eureka.service.url' AND "IsDeleted" = 0;

-- 多节点集群示例（英文逗号分隔所有 configservice 节点）
UPDATE "ApolloConfigDB"."ServerConfig"
SET "Value" = 'http://10.0.0.11:8080/eureka/,http://10.0.0.12:8080/eureka/'
WHERE "Key" = 'eureka.service.url' AND "IsDeleted" = 0;
```

---

## 五、单节点部署

适用场景：开发、测试或单机快速验证环境。

### 1. 解压发布包

```bash
mkdir -p /opt/apollo-dm
tar -xzf apollo-dm-2.4.0.tar.gz -C /opt/apollo-dm --strip-components=1
cd /opt/apollo-dm
```

### 2. 修改配置文件

依次编辑以下 4 个配置文件，替换数据库连接信息与本机可访问 IP（**切勿提交真实密码到代码仓库**）：

1. `configservice/config/application.properties`
   ```properties
   server.port=8080
   spring.datasource.url=jdbc:dm://<DB_HOST>:<DB_PORT>?SCHEMA=ApolloConfigDB
   spring.datasource.username=<DB_USER>
   spring.datasource.password=<DB_PASSWORD>
   eureka.instance.hostname=<NODE_IP>
   eureka.instance.ip-address=<NODE_IP>
   eureka.client.serviceUrl.defaultZone=http://<NODE_IP>:8080/eureka/
   ```
2. `adminservice/config/application.properties`
   ```properties
   server.port=8090
   spring.datasource.url=jdbc:dm://<DB_HOST>:<DB_PORT>?SCHEMA=ApolloConfigDB
   spring.datasource.username=<DB_USER>
   spring.datasource.password=<DB_PASSWORD>
   eureka.instance.hostname=<NODE_IP>
   eureka.instance.ip-address=<NODE_IP>
   eureka.client.serviceUrl.defaultZone=http://<NODE_IP>:8080/eureka/
   ```
3. `portal/config/application.properties`
   ```properties
   server.port=8070
   spring.datasource.url=jdbc:dm://<DB_HOST>:<DB_PORT>?SCHEMA=ApolloPortalDB
   spring.datasource.username=<DB_USER>
   spring.datasource.password=<DB_PASSWORD>
   spring.profiles.active=auth,dm
   ```
4. `portal/config/apollo-env.properties`
   ```properties
   local.meta=http://<NODE_IP>:8080
   dev.meta=http://<NODE_IP>:8080
   ```

收敛配置文件权限：

```bash
chmod 600 /opt/apollo-dm/*/config/application.properties
```

### 3. 一键启动与停止

```bash
# 按 configservice -> adminservice -> portal 顺序启动并自动等待就绪
./scripts/start.sh

# 优雅停止全部服务
./scripts/stop.sh
```

> 默认日志输出在 `/opt/apollo-dm/logs/apollo-dm-{configservice,adminservice,portal}.log`，可通过 `APOLLO_DM_LOG_DIR` 与 `JVM_OPTS` 环境变量自定义。

### 4. 验证部署

```bash
# 1. 验证 ConfigService 注册表
curl -s http://<NODE_IP>:8080/services/config

# 2. 验证 AdminService 注册表
curl -s http://<NODE_IP>:8080/services/admin

# 3. 验证 Portal 健康状态（返回 status: UP）
curl -s http://<NODE_IP>:8070/health
```

浏览器打开 `http://<NODE_IP>:8070`，使用默认账号 **`apollo / admin`** 登录（生产环境请立即修改默认密码）。

---

## 六、多节点高可用集群部署

适用场景：生产环境及高可用预发/测试环境。

### 1. 推荐拓扑

| 节点 | 示例 IP | 部署角色 | 开放端口 |
| :--- | :--- | :--- | :--- |
| **节点 A** | `10.0.0.11` | `configservice` + `adminservice` | `8080`、`8090` |
| **节点 B** | `10.0.0.12` | `configservice` + `adminservice` | `8080`、`8090` |
| **节点 C（及 D）** | `10.0.0.13` | `portal`（支持多台，已通过达梦 `SPRING_SESSION` 共享登录态） | `8070` |
| **Nginx / SLB** | `apollo-meta.example.com` | 代理节点 A/B 的 `8080`（统一 Meta 入口）及 Portal `8070` | `80` / `443` |

> 若仅规划 2 台服务器，可将 `portal` 同布在节点 A/B 上，每台同时运行三件套。

### 2. 数据库多节点 Eureka 配置（最关键）

将所有 `configservice` 节点的 Eureka 地址用英文逗号拼接写入 `ApolloConfigDB."ServerConfig"`：

```sql
UPDATE "ApolloConfigDB"."ServerConfig"
SET "Value" = 'http://10.0.0.11:8080/eureka/,http://10.0.0.12:8080/eureka/'
WHERE "Key" = 'eureka.service.url' AND "IsDeleted" = 0;
```

### 3. 各节点差异化配置

每台机器解压同一份 `apollo-dm-2.4.0.tar.gz`，仅修改本机负责角色的配置文件：

- **节点 A（`10.0.0.11`）**：`configservice` 与 `adminservice` 的 `config/application.properties`
  ```properties
  eureka.instance.hostname=10.0.0.11
  eureka.instance.ip-address=10.0.0.11
  eureka.instance.prefer-ip-address=true
  eureka.client.serviceUrl.defaultZone=http://10.0.0.11:8080/eureka/,http://10.0.0.12:8080/eureka/
  ```
- **节点 B（`10.0.0.12`）**：同上，将 `hostname` 与 `ip-address` 改为 `10.0.0.12`
  ```properties
  eureka.instance.hostname=10.0.0.12
  eureka.instance.ip-address=10.0.0.12
  eureka.instance.prefer-ip-address=true
  eureka.client.serviceUrl.defaultZone=http://10.0.0.11:8080/eureka/,http://10.0.0.12:8080/eureka/
  ```
- **节点 C（`10.0.0.13`，Portal）**：`portal/config/apollo-env.properties`
  ```properties
  # 推荐：指向 Nginx / SLB 统一 Meta 入口
  dev.meta=http://apollo-meta.example.com
  # 备选（无 LB 时）：英文逗号分隔直连多个 configservice
  # dev.meta=http://10.0.0.11:8080,http://10.0.0.12:8080
  ```

### 4. 分节点按角色启动

```bash
# 1. 节点 A、节点 B 先启动 configservice
./scripts/start.sh configservice

# 2. 两台 configservice 就绪后，节点 A、节点 B 启动 adminservice
./scripts/start.sh adminservice

# 3. 节点 C 启动 portal
./scripts/start.sh portal
```

按角色停止示例：
```bash
# 节点 A / B
./scripts/stop.sh adminservice configservice
# 节点 C
./scripts/stop.sh portal
```

### 5. Nginx 统一入口参考配置

> **关键参数**：Apollo 客户端对 `/notifications/v2` 采用 **60 秒长轮询**，`proxy_read_timeout` 必须大于 60s（建议 `90s`），否则会频繁 504 断连。

```nginx
upstream apollo_meta {
    server 10.0.0.11:8080 max_fails=3 fail_timeout=30s;
    server 10.0.0.12:8080 max_fails=3 fail_timeout=30s;
}

server {
    listen 80;
    server_name apollo-meta.example.com;

    location / {
        proxy_pass http://apollo_meta;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_connect_timeout 5s;
        proxy_read_timeout 90s;
        proxy_send_timeout 90s;
    }
}
```

### 6. 集群验证

```bash
# 分别请求节点 A 和节点 B，均应同时返回 2 个 configservice 与 2 个 adminservice 实例
curl -s http://10.0.0.11:8080/services/config
curl -s http://10.0.0.12:8080/services/config
curl -s http://10.0.0.11:8080/services/admin
curl -s http://10.0.0.12:8080/services/admin

# 验证统一 Meta 入口
curl -s http://apollo-meta.example.com/services/config
```

### 7. 生产安全与运维建议

- **网络隔离**：`AdminService (8090)` 仅允许 Portal 节点访问，或开启 `admin-service.access.control.enabled=true`；Portal 避免直接暴露公网，修改默认 `apollo` 密码并建议接入 LDAP / OIDC。
- **数据高可用**：达梦数据库建议部署主备 / 数据守护集群并配置每日定时备份。
- **进程托管**：生产环境建议结合 `systemd` 或容器编排托管三服务进程。

---

## 七、业务客户端接入与切集群

### 1. 基础接入参数

业务服务启动时必须指定非 `LOCAL` 的环境（如 `-Denv=DEV` / `-Denv=PRO`）及 Meta 地址：

```bash
# 接入单节点
java -Denv=DEV -Dapollo.meta=http://10.0.0.11:8080 -jar your-app.jar

# 接入集群（通过 Nginx/SLB 统一入口）
java -Denv=PRO -Dapollo.meta=http://apollo-meta.example.com -jar your-app.jar

# 接入集群（无 LB，英文逗号分隔多节点，Apollo Client 1.1+ 原生支持探活与故障摘除）
java -Denv=PRO -Dapollo.meta=http://10.0.0.11:8080,http://10.0.0.12:8080 -jar your-app.jar
```

> **Meta 地址优先级**：`-Dapollo.meta` > 环境变量 `APOLLO_META` > `/opt/settings/server.properties` > `META-INF/app.properties` > `-Ddev_meta`。

### 2. 单机平滑切换至集群

已完成接入的业务服务从单机切到集群时**无需修改业务代码、无需重新打包**，只需在启动脚本中通过 `-Dapollo.meta` 指定集群统一入口或多节点地址并重启即可。

> **注意**：请确保业务启动类中没有 `System.setProperty("env", ...)` 无条件覆盖外部传入的 `-Denv` 参数，否则可能落入 `LOCAL` 模式导致不拉取远端配置。

### 3. 连通性核验

1. 应用日志出现 `Environment is set to [DEV/PRO]` 及目标 Meta 地址，且**无** `Apollo is in local mode!`；
2. 业务机 `/opt/data/<appId>/config-cache/` 下缓存文件时间戳更新为最新；
3. Apollo Portal 对应命名空间的「实例列表」中展示出业务节点 IP，且修改发布后秒级生效。

---

## 八、常见问题排查（FAQ）

| 现象 | 原因 | 处理方式 |
| :--- | :--- | :--- |
| 客户端日志打印 `Apollo is in local mode!` | 实际运行期 `env=LOCAL`（未传 `-Denv` 或被业务启动类覆盖） | 启动参数传 `-Denv=DEV`（或 `PRO`），并检查业务代码勿覆盖已设置的 `env` |
| `/services/config` 混入非预期端口或旧节点 | `ApolloConfigDB."ServerConfig"` 中 `eureka.service.url` 配置不正确 | 更新为实际 `configservice` 节点地址并重启 `configservice` 与 `adminservice` |
| Portal 登录提示用户名或密码错误（账号无误） | 未激活 `dm` profile，走了 MySQL 反引号登录 SQL | 确认 `portal/config/application.properties` 配置 `spring.profiles.active=auth,dm` |
| 超管 `apollo` 进入「应用管理」提示无权限 | 绕过 Portal 直接插表建应用，遗漏 `ApolloPortalDB."Permission"` 记录 | 统一通过 Portal 页面创建应用与命名空间，避免手工插库漏建 RBAC 权限 |
| Portal 浏览器访问报 Session 反序列化 500 | 浏览器残留同域名其他版本的旧 Cookie | 清理浏览器 Cookie 或修改 `server.servlet.session.cookie.name` |
