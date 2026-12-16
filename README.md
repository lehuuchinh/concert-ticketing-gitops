# concert-ticketing-gitops

Repo **cấu hình triển khai** (GitOps) của hệ thống đặt vé concert phân tán.
Mã nguồn ở repo [`concert-ticketing`](https://github.com/lehuuchinh/concert-ticketing).

> Nguyên tắc: **cluster luôn giống repo này.** Muốn đổi gì trên cluster thì commit vào đây,
> ArgoCD (chạy trong cluster) tự kéo về và áp dụng. Không `kubectl apply` bằng tay.

```
k8s/                      ArgoCD theo dõi thư mục này
  kustomization.yaml      danh sách manifest + image đang chạy (CI tự sửa dòng newTag)
  config.env              cấu hình chung; đổi file này thì các pod tự khởi động lại
  00-base.yaml            namespace, ServiceAccount, phân quyền
  10-redis.yaml           cụm Redis (1 bản chính + 2 bản sao) và 3 Sentinel
  11-postgres.yaml        PostgreSQL (StatefulSet + ổ đĩa)
  20-apps.yaml            booking-api (+HPA), order-worker, loadgen, control-plane
  redis/                  script khởi động Redis và Sentinel, pipeline chép từ repo mã nguồn sang
argocd/
  install/                cài ArgoCD v3.6.4, đã chỉnh tài nguyên cho GKE Autopilot
  application.yaml        khai báo Application "concert-ticketing"
```

## Luồng triển khai

```
push code ─► GitHub Actions (repo concert-ticketing)
              1. Test   typecheck + test nguyên tử với Redis thật
              2. Build  docker build
              3. Scan   Trivy quét lỗ hổng image
              4. Push   Artifact Registry (đăng nhập bằng Workload Identity Federation, không có file key)
              5. Commit sửa newTag trong k8s/kustomization.yaml của repo NÀY
                         │
                         ▼
             ArgoCD thấy commit mới ─► so sánh với cluster (OutOfSync) ─► sync ─► rolling update
```

## Các thao tác thường gặp

| Muốn | Làm |
|---|---|
| Triển khai phiên bản mới | Push code vào `concert-ticketing`, pipeline tự lo |
| Rollback | `git revert <commit deploy>` trong repo này rồi push |
| Đổi giới hạn HPA, tài nguyên, biến môi trường | Sửa file trong `k8s/`, commit, push |
| Ai đó sửa tay trên cluster (`kubectl edit`) | ArgoCD tự kéo về giống git (self-heal) |

## Số pod không do git quyết định

`argocd/application.yaml` bỏ qua trường `replicas` của mọi Deployment/StatefulSet
(`ignoreDifferences` + `RespectIgnoreDifferences=true`), vì số pod được thay đổi bởi:

- **HPA**: `booking-api` tự tăng 3 → 12 pod theo CPU,
- **dashboard**: nút +/− scale `order-worker`, `loadgen` (demo chịu lỗi, dồn hàng đợi),
- **`pause.sh` / `resume.sh`**: đưa mọi thứ về 0 để tiết kiệm chi phí.

Nếu không bỏ qua, self-heal sẽ kéo số pod về như git sau vài giây: HPA mất tác dụng và
`pause.sh` vừa tắt đã bị bật lại. Muốn đổi số pod lâu dài thì sửa `minReplicas`/`maxReplicas` của HPA.

## Secret không nằm trong git

Mật khẩu PostgreSQL và mật khẩu dashboard (`flashsale-secrets`) được tạo một lần bằng
`scripts/bootstrap.sh` của repo mã nguồn. ArgoCD không quản lý secret này nên không xóa nó.
Hướng mở rộng: Sealed Secrets hoặc External Secrets + Google Secret Manager.
