create or replace function public.consume_ai_request(p_user uuid, p_group uuid, p_limit integer) returns boolean
language plpgsql security definer set search_path = '' as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user::text, 0));
  if (select coalesce(sum(requests), 0) from public.ai_usage where user_id = p_user and usage_date = d) >= p_limit then
    return false;
  end if;
  insert into public.ai_usage(user_id, group_id, usage_date, requests) values (p_user, p_group, d, 1)
  on conflict (user_id, group_id, usage_date) do update set requests = public.ai_usage.requests + 1;
  return true;
end $$;
create or replace function public.refund_ai_request(p_user uuid, p_group uuid) returns void
language sql security definer set search_path = '' as $$
  update public.ai_usage set requests = greatest(requests - 1, 0)
  where user_id = p_user and group_id = p_group and usage_date = (now() at time zone 'Asia/Kolkata')::date;
$$;
revoke all on function public.consume_ai_request(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.refund_ai_request(uuid, uuid) from public, anon, authenticated;
grant execute on function public.consume_ai_request(uuid, uuid, integer) to service_role;
grant execute on function public.refund_ai_request(uuid, uuid) to service_role;
