// 确认由浏览器完成。表单仍由服务器检查权限与 CSRF 令牌。
document.addEventListener("submit", (event) => {
  const message = event.target.dataset.confirm;
  if (message && !window.confirm(message)) {
    event.preventDefault();
  }
});
