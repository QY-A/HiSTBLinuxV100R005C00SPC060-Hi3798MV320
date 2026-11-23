# 网络代理配置（用户提供，实测有效）

## 代理地址
- HTTP 正向代理：`http://192.168.10.241:8502`
- 实测：GitHub API 通、codeload 下载 2.83 MB/s、**支持 Range**

## 用法

### curl 经代理下载
```bash
curl -L -x "http://192.168.10.241:8502" --retry 8 --retry-all-errors -o 输出文件 "https://..."
```

### git 经代理
```bash
git -c http.proxy=http://192.168.10.241:8502 clone --depth 1 <url>
```

### 环境变量（给 MSYS2 里的工具用）
```bash
export http_proxy=http://192.168.10.241:8502
export https_proxy=http://192.168.10.241:8502
```

## 注意事项
- 这是用户内网机器的代理，可能随时下线；下载大文件用 `--retry-all-errors` 兜底。
- 直连 codeload 也能通但偶发超时/串流异常（之前下出 1635MB 污染文件），**大文件优先走代理**。
