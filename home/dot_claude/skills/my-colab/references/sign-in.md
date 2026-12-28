# Colab CLI のサインイン


標準の OAuth 認可を求められたら、ユーザーに自分の端末で `colab sessions` を実行してもらう。
CLI が表示する URL を開き、Colab の利用枠がある Google アカウントで同意し、
表示された認可コードを端末のプロンプトへ入力する。認可コードはチャットに貼らない。
インストール済み CLI が OAuth クライアント設定を要求する場合は、用意済みのファイルを
`colab --client-oauth-config /path/to/client.json sessions` で指定するか、ADC を使う。
設定ファイルを指定した場合は、停止と確認を含む後続のコマンドにも同じグローバルオプションを付ける。

ADC を使う場合は、ユーザーの端末で次を実行する。

```bash
gcloud auth application-default login \
  --scopes=openid,https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/colaboratory
colab --auth=adc sessions
```

ADC で続ける場合は、停止と確認を含むすべてのコマンドで `--auth=adc` をサブコマンドの前に置く。
ユーザー操作が必要な場合は、必要なコマンドを伝え、サインイン後は `colab sessions` から再開する。

参照先は [公式 Colab CLI](https://github.com/googlecolab/google-colab-cli) と
[Colab の利用制限と GPU](https://research.google.com/colaboratory/faq.html)。
